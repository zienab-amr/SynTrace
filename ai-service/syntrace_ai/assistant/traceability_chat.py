"""Explicit bilingual lookup commands. Button clicks always start a new read."""
import re

from syntrace_ai.assistant.traceability_client import lookup

_COMMAND = re.compile(r"^(traceability|تتبع)\s*:\s*(?:\[([^\]\r\n]+)\]\s*)?(.*)$", re.I | re.S)


def matches(request):
    return not request.transcript and _COMMAND.fullmatch(request.question.strip()) is not None


def answer(request):
    prefix, project, term = _COMMAND.fullmatch(request.question.strip()).groups()
    ar = prefix == "تتبع"
    result = lookup(request, term, project=project)
    choices = []
    if result.status == "projects":
        text = "تقصدي أنهي مشروع؟" if ar else "Which project should I check?"
        choices = [f"{prefix}: [{pid}] {term}" for pid in result.items]
    elif result.status == "ambiguous":
        text = ("اختاري المتطلب بالمعرّف أو اكتبي وصف أدق. بعرض لحد ٤ نتائج."
                if ar else "Choose a requirement by ID or narrow the search. Showing up to 4 matches.")
        scope = f"[{project}] " if project else ""
        for item in result.items:
            rid = item["citation"]["requirementId"]
            label = " ".join(item["requirement"].split())[:100]
            text += f"\n{rid} — {label}"
            choices.append(f"{prefix}: {scope}{rid}")
    elif result.status == "verified":
        item = result.evaluation
        label = " ".join(item["requirement"].split())[:240]
        version = item["citation"]["sourceVersion"]
        text = (f"راجعت أدلة المتطلب «{label}» على إصدار المصدر رقم {version}."
                if ar else f"I checked the evidence for “{label}” against source version {version}.")
    elif result.status == "changed":
        text = "تعذّرت قراءة نسخة مستقرة. جرّبي تاني." if ar else "I couldn't get a stable read. Please retry."
    elif result.status == "invalid":
        text = "اكتبي وصف من ١ إلى ٢٠٠ حرف." if ar else "Enter a search term of 1–200 characters."
    else:
        text = ("مقدرتش أتحقق من المتطلب في نطاق صلاحياتك."
                if ar else "I couldn't verify the requirement within your access scope.")
    return dict(status="ok" if choices or result.status == "verified" else "no_results",
                answer=text, choices=choices, source="clarification" if choices else "traceability")
