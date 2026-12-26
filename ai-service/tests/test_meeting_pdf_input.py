"""PDF input, page provenance and redaction. No network or model keys required."""
import base64
import io
import os
from pathlib import Path

import pytest
from reportlab.pdfgen.canvas import Canvas
from test_live_operations import room, pytestmark as neo4j_only

from syntrace_ai.meetings.errors import MeetingError
from syntrace_ai.meetings.pdf_input import evidence_pages, read_pdf
from syntrace_ai.meetings.text import evidence_lines, MAX_PDF_BYTES


def document(*pages):
    out = io.BytesIO()
    pdf = Canvas(out)
    for text in pages:
        if callable(text):
            text(pdf)
        elif text:
            pdf.drawString(50, 720, text)
        pdf.showPage()
    pdf.save()
    return base64.b64encode(out.getvalue()).decode()


def test_original_pages_survive_empty_page_and_redaction():
    value = document("Contact pat@example.org for access.", None, "The app must support dark mode.")
    text, info = read_pdf(value, 1000)
    assert "pat@example.org" not in text
    assert info["unreadable_pages"] == [2]
    assert info["ocr_pages"] == []
    lines = evidence_lines("The app must support dark mode.", text)
    assert evidence_pages(info["page_starts"], lines) == [3]
    assert evidence_pages(info["page_starts"], [1, 1, *lines]) == [1, 3]


@pytest.mark.parametrize("value", ["%%", "eA==", "JVBERi0xLjQK"])
def test_invalid_input(value):
    with pytest.raises(MeetingError):
        read_pdf(value, 1000)


def test_limits_and_empty_document():
    for value, status in [(document(None), 422), (document("x"*50), 413),
                          (document(*(["page"]*101)), 413),
                          (base64.b64encode(b"%PDF-" + bytes(MAX_PDF_BYTES)), 413)]:
        with pytest.raises(MeetingError) as exc:
            read_pdf(value, 30)
        assert exc.value.status == status


def test_digital_arabic_keeps_word_order_and_english_terms():
    from fpdf import FPDF
    font = next((p for p in (Path("C:/Windows/Fonts/arial.ttf"),
                             Path("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf")) if p.exists()), None)
    if not font:
        pytest.skip("requires Arabic font")
    pdf = FPDF()
    pdf.add_font("Body", fname=str(font))
    pdf.add_page()
    pdf.set_font("Body", size=14)
    pdf.set_text_shaping(True)
    line = "تسجيل الدخول باستخدام Google Workspace على الهاتف"
    pdf.multi_cell(175, 10, line)
    text, info = read_pdf(base64.b64encode(pdf.output()), 5000)
    assert text == line
    assert not info["ocr_pages"]


def test_scanned_page_in_mixed_document():
    tessdata = Path(os.getenv("TESSDATA_PREFIX", "/usr/share/tesseract-ocr/5/tessdata"))
    if not all((tessdata / f"{lang}.traineddata").exists() for lang in ("ara", "eng")):
        pytest.skip("requires Arabic and English Tesseract data")
    from PIL import Image, ImageDraw, ImageFont
    from reportlab.lib.utils import ImageReader
    font = next((p for p in (Path("C:/Windows/Fonts/arial.ttf"),
                             Path("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf")) if p.exists()), None)
    if not font:
        pytest.skip("requires a TrueType test font")
    image = Image.new("RGB", (1400, 240), "white")
    ImageDraw.Draw(image).text((40, 60), "Customer login is required", fill="black",
                               font=ImageFont.truetype(str(font), 72))
    value = document("Project requirements for client review",
                     lambda canvas: canvas.drawImage(ImageReader(image), 40, 520, 500, 86))
    text, info = read_pdf(value, 5000)
    assert info["ocr_pages"] == [2]
    assert "login" in text.lower()
    assert evidence_pages(info["page_starts"], evidence_lines("login", text)) == [2]


@neo4j_only
@pytest.mark.parametrize("kind, expected", [
    ("transcript", "meeting transcript"), ("client_document", "client document"),
    (None, "client document"),
])
def test_pdf_request_through_review(room, kind, expected, monkeypatch):
    import json
    from syntrace_ai.meetings import meeting_agent, meeting_notes as mn

    quote = "The app must support dark mode."
    payload = dict(**room.scope, sourceId=room.meeting, projectKey=room.project,
                   sourceType="pdf", title="Kickoff", pdfBase64=document(
                       "Contact pat@example.org for access.", None, quote))
    if kind:
        payload["pdfKind"] = kind
    response = room.client.post("/meetings", headers=room.headers, json=payload)
    assert response.status_code == 202
    assert response.json()["pdfKind"] == (kind or "client_document")
    assert response.json()["pageCount"] == 3
    assert response.json()["unreadablePages"] == [2]
    uid, job = room.jobs[0]
    monkeypatch.setattr(mn, "suggest_links", lambda *args: None)
    monkeypatch.setattr(mn.requirement_writer, "write", lambda *args: None)
    monkeypatch.setattr(meeting_agent, "analyze", lambda *args: (None, None))
    prompts = []

    def model(prompt):
        prompts.append(prompt)
        return json.dumps({"items": [{"type": "requirement", "text": "Support dark mode", "evidence": quote}]})

    mn.process_job(uid, job, llm=model)
    assert prompts and expected in prompts[0]
    assert all("pat@example.org" not in prompt for prompt in prompts)
    result = room.client.get("/meetings/" + room.meeting, headers=room.headers,
                             params=dict(companyId=room.tenant, allowedProjects=room.project)).json()
    assert result["status"] == "pending_review"
    assert result["items"][0]["evidencePages"] == [3]
    assert result["items"][0]["evidence"] == quote


def test_private_original_page_preview(monkeypatch):
    from fastapi.testclient import TestClient
    from syntrace_ai.api import ai_service
    monkeypatch.setenv("AI_API_KEY", "preview-test")
    client = TestClient(ai_service.app)
    path = "/internal/meeting-pdf/pages/"
    headers = {"Content-Type": "application/pdf", "X-Internal-Api-Key": "preview-test"}
    raw = base64.b64decode(document(None, "Second page"))
    assert client.post(path + "1", content=raw).status_code in (401, 403)
    a, b = [client.post(path + n, content=raw, headers=headers) for n in ("1", "2")]
    assert a.status_code == b.status_code == 200
    assert a.content != b.content and b.content.startswith(b"\x89PNG")
    assert b.headers["cache-control"] == "no-store"
    for n in ("0", "3", "101"):
        assert client.post(path + n, content=raw, headers=headers).status_code in (404, 422)


def test_recovery_requires_explicit_scoped_result(monkeypatch):
    from fastapi.testclient import TestClient
    from syntrace_ai.api import ai_service as api
    from syntrace_ai.meetings import meeting_notes as mn
    from uuid import uuid4
    monkeypatch.setenv("AI_API_KEY", "test")
    monkeypatch.setattr(api.lifecycle, "revision", lambda _: "active")
    client = TestClient(api.app)
    sid = str(uuid4())
    params = {"projectKey": "p", "companyId": "lab"}
    path = "/internal/meeting-pdf/" + sid + "/presence"
    assert client.get(path, params=params).status_code in (401, 403)
    def get():
        return client.get(path, params=params, headers={"X-Internal-Api-Key": "test"})
    rows = []
    monkeypatch.setattr(mn, "run_query", lambda *a, **kw: rows)
    rows = None
    assert get().status_code == 503
    rows = []
    assert get().json() == dict(params, sourceId=sid, present=False)
    rows.append(dict(tenant="lab", project="P", kind="pdf"))
    assert get().json()["present"] is True
    rows[0]["tenant"] = "other"
    assert get().status_code == 409
    monkeypatch.setattr(mn, "run_query", lambda *a, **kw: 1 / 0)
    assert get().status_code >= 500


def test_reader_releases_capacity_after_timeout(monkeypatch):
    import subprocess
    from syntrace_ai.meetings import pdf_input
    def slow(*args, **kwargs):
        raise subprocess.TimeoutExpired("reader", kwargs["timeout"])
    monkeypatch.setattr(pdf_input.subprocess, "run", slow)
    for _ in range(4):
        with pytest.raises(MeetingError, match="timed out") as failure:
            pdf_input.render_page(b"%PDF-1", 1)
        assert failure.value.status == 503
