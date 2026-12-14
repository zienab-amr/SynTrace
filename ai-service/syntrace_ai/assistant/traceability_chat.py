"""Traceability chat. A button selection always starts a new authorized lookup."""
from syntrace_ai.assistant.traceability_client import lookup
from syntrace_ai.assistant.traceability_intent import parse
from syntrace_ai.assistant.traceability_report import render


def matches(request):
    return parse(request) is not None


def answer(request):
    intent = parse(request)
    prefix, project, term, ar = intent.command(), intent.project, intent.term, intent.arabic
    links = []
    if not term.strip():
        return dict(status="ok", source="clarification", links=[], choices=[],
                    answer="إيه اسم المتطلب أو المعرّف بتاعه؟" if ar else "Which requirement name or ID should I check?")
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
        text, links = render(result.evaluation, intent)
    elif result.status == "changed":
        text = "تعذّرت قراءة نسخة مستقرة. جرّبي تاني." if ar else "I couldn't get a stable read. Please retry."
    elif result.status == "invalid":
        text = "اكتبي وصف من ١ إلى ٢٠٠ حرف." if ar else "Enter a search term of 1–200 characters."
    else:
        text = ("مقدرتش أتحقق من المتطلب في نطاق صلاحياتك."
                if ar else "I couldn't verify the requirement within your access scope.")
    return dict(status="ok" if choices or result.status == "verified" else "no_results",
                answer=text, links=links, choices=choices, source="clarification" if choices else "traceability")
