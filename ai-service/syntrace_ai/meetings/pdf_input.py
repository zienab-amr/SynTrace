"""Meeting PDFs are decoded in a bounded child process, before the source is saved."""
import base64
import binascii
import json
import os
from pathlib import Path
import subprocess
import sys
import threading

from .errors import MeetingError
from .text import MAX_PDF_BYTES, mask_sensitive

# Bound both active work and waiting requests. Leave time for the 90s gateway.
_SLOT = threading.BoundedSemaphore(1)
_ADMISSION = threading.BoundedSemaphore(3)


def read_pdf(encoded, char_limit):
    try:
        data = base64.b64decode(encoded, validate=True)
    except (ValueError, binascii.Error):
        raise MeetingError("Invalid PDF encoding") from None
    payload = _reader(data, [str(char_limit)])
    return _extract(payload)


def render_page(data, number):
    if not 1 <= number <= 100:
        raise MeetingError("Invalid PDF page", 404)
    return _reader(data, ["page", str(number)])


def _reader(data, args):
    if len(data) > MAX_PDF_BYTES:
        raise MeetingError("Choose a PDF up to 10 MiB", 413)
    if not data.startswith(b"%PDF-"):
        raise MeetingError("Choose a valid PDF", 422)
    if not _ADMISSION.acquire(blocking=False):
        raise MeetingError("PDF reader is busy. Try again shortly.", 503)
    try:
        if not _SLOT.acquire(timeout=4):
            raise MeetingError("PDF reader is busy. Try again shortly.", 503)
        try:
            return _process(data, args)
        finally:
            _SLOT.release()
    finally:
        _ADMISSION.release()


def _process(data, args):
    try:
        env = {k: os.environ[k] for k in ("PATH", "SystemRoot", "TESSDATA_PREFIX", "PYTHONPATH",
                                        "TEMP", "TMP") if k in os.environ}
        env["OMP_THREAD_LIMIT"] = "1"
        result = subprocess.run([sys.executable, str(Path(__file__).with_name("pdf_reader.py")),
                                 *args], input=data, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, env=env, timeout=25 if args[0] == "page" else 65, check=True)
        if args[0] == "page":
            if not result.stdout.startswith(b"\x89PNG\r\n\x1a\n"):
                raise MeetingError("Page not available.", 422)
            return result.stdout
        return json.loads(result.stdout)
    except subprocess.TimeoutExpired:
        raise MeetingError("PDF reading timed out. Retry or split the document.", 503) from None
    except (OSError, subprocess.CalledProcessError, ValueError):
        raise MeetingError("Could not read this PDF. Try a smaller, unlocked PDF.", 422) from None


def _extract(payload):
    if "error" in payload:
        raise MeetingError(payload["error"], payload["status"])
    pages = payload["pages"]
    if len("".join(pages).strip()) < 20:
        raise MeetingError("Not enough readable text. Use a clearer scan or paste the text.", 422)
    # Mask before computing page starts, so offsets match the exact text used by evidence_lines.
    masked = [mask_sensitive(page) for page in pages]
    starts, line = [], 1
    for page in masked:
        starts.append(line)
        line += page.count("\n") + 2
    return "\n\n".join(masked), dict(page_starts=starts, ocr_pages=payload["ocr"],
                                      unreadable_pages=payload["empty"])


def evidence_pages(starts, lines):
    from bisect import bisect_right
    return sorted({bisect_right(starts, n) for n in lines if n > 0}) if starts else []
