"""Isolated PDFium/Tesseract adapter. No file paths or executable arguments from users."""
import json
import math
import os
import re
import unicodedata
import sys
from contextlib import ExitStack, closing

MAX_PAGES = 100
MAX_SCANS = 12


def failure(message, status=422):
    return {"error": message, "status": status}


def _logical_text(layer):
    """PDFium can return Arabic words in left-to-right visual order.

    Only reverse an Arabic-dominant line when its glyph coordinates confirm
    that ordering. Keep contiguous English words, codes and digits together.
    """
    raw = layer.get_text_range()
    if not raw or not re.search(r"[\u0600-\u06ff]", raw):
        return raw.strip()
    if len(raw) != layer.count_chars():
        return raw.strip()
    lines = []
    for match in re.finditer(r"[^\r\n]+", raw):
        line = match.group()
        words = list(re.finditer(r"\S+", line))
        arabic = [i for i, word in enumerate(words)
                  if any(unicodedata.bidirectional(ch) == "AL" for ch in word.group())]
        if len(arabic) >= 2 and len(arabic) * 2 >= len(words):
            def x(index):
                return layer.get_charbox(match.start() + words[index].start())[0]
            if x(arabic[0]) < x(arabic[-1]):
                groups = []
                previous = False
                indices = set(arabic)
                for index, word in enumerate(words):
                    foreign = index not in indices
                    if foreign and previous:
                        groups[-1] += " " + word.group()
                    else:
                        groups.append(word.group())
                    previous = foreign
                line = " ".join(reversed(groups))
        lines.append(line)
    return "\n".join(lines).strip()


def render(data, number):
    import io
    import pypdfium2 as pdf
    with closing(pdf.PdfDocument(data)) as doc:
        if not 1 <= number <= len(doc) <= MAX_PAGES or pdf.raw.FPDF_GetSecurityHandlerRevision(doc) >= 0:
            raise ValueError
        with closing(doc[number - 1]) as page:
            width, height = page.get_size()
            if not all(math.isfinite(d) and d > 0 for d in (width, height)):
                raise ValueError
            with closing(page.render(scale=1800 / max(width, height))) as bitmap:
                out = io.BytesIO()
                bitmap.to_pil().convert("RGB").save(out, format="PNG")
                return out.getvalue()


def read(data, limit):
    import pypdfium2 as pdf
    with ExitStack() as stack:
        doc = stack.enter_context(closing(pdf.PdfDocument(data)))
        if pdf.raw.FPDF_GetSecurityHandlerRevision(doc) >= 0:
            return failure("Upload an unlocked PDF.")
        if len(doc) > MAX_PAGES:
            return failure("Split the PDF into files of at most 100 pages.", 413)
        pages, scans, empty = [], [], []
        remaining = limit - max(0, len(doc) - 1) * 2
        engine = None
        for number in range(1, len(doc) + 1):
            with closing(doc[number - 1]) as page:
                with closing(page.get_textpage()) as layer:
                    if layer.count_chars() > limit:
                        return failure("Document too long. Split it into smaller files.", 413)
                    text = _logical_text(layer) if layer.count_chars() else ""
                # Keep embedded text whenever possible. A page number alone is not a text layer.
                if len(text) < 20 and any(page.get_objects(filter=[pdf.raw.FPDF_PAGEOBJ_IMAGE])):
                    if len(scans) >= MAX_SCANS:
                        return failure("Split the PDF into files of at most 12 scanned pages.", 413)
                    if engine is None:
                        try:
                            from tesserocr import PyTessBaseAPI
                            engine = stack.enter_context(PyTessBaseAPI(
                                path=os.getenv("TESSDATA_PREFIX", "/usr/share/tesseract-ocr/5/tessdata"),
                                lang="ara+eng"))
                        except (ImportError, RuntimeError, OSError):
                            return failure("Arabic and English OCR is unavailable. Upload a text PDF.", 503)
                    scans.append(number)
                    w, h = page.get_size()
                    if not (0 < w <= 14400 and 0 < h <= 14400):
                        return failure("Invalid PDF page dimensions.")
                    scale = min(3, 3000 / max(w, h), math.sqrt(5000000 / (w * h)))
                    with closing(page.render(scale=scale, grayscale=True)) as bitmap:
                        engine.SetImage(bitmap.to_pil())
                        recognized = engine.GetUTF8Text().strip()
                        if len(recognized) > len(text):
                            text = recognized
                        elif not recognized:
                            empty.append(number)
                        engine.Clear()
                if not text and number not in empty:
                    empty.append(number)
                # Directional markers from OCR are layout hints, not part of a quote.
                text = "\n".join(text.splitlines()).translate(dict.fromkeys((0x200E, 0x200F, 0x061C)))
                remaining -= len(text)
                if remaining < 0:
                    return failure("Document too long. Split it into smaller files.", 413)
                pages.append(text)
        return dict(pages=pages, ocr=scans, empty=empty)


if __name__ == "__main__":
    if sys.platform == "linux":
        import resource
        resource.setrlimit(resource.RLIMIT_CPU, (40, 41))
        resource.setrlimit(resource.RLIMIT_AS, (1536 << 20, 1536 << 20))
    try:
        if sys.argv[1] == "page":
            sys.stdout.buffer.write(render(sys.stdin.buffer.read(), int(sys.argv[2])))
            sys.exit(0)
        response = read(sys.stdin.buffer.read(), int(sys.argv[1]))
    except Exception:
        response = failure("Could not read this PDF. Check that it is valid and unlocked.")
    print(json.dumps(response))
