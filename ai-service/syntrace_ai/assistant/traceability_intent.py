"""Deterministic routing. Only the lookup term and a checked project selector cross the boundary."""
import re
from dataclasses import dataclass

from syntrace_ai.assistant.traceability_client import approval_id

_TOPICS = {
    "coverage": r"\bcoverage\b|تغطي[هة]",
    "tests": r"\b(?:tests?|tested|testing|passed|failed|blocked|ci)\b|اختبار|اتجرب|اتختبر|تيست",
    "defects": r"\b(?:bugs?|defects?|retest\w*|fixed)\b|عيوب|عيب|باج|اتصلح|إعادة اختبار|اعادة اختبار",
    "links": r"\b(?:prs?|pull requests?|commits?|code files?|links?|linked|github|implementation)\b|روابط|مرتبط|مربوط|كوميت|تنفيذ",
    "impact": r"\b(?:impact|affected|impacted)\b|تأثير|تاثير|هيتأثر|اتأثر",
    "delivery": r"\b(?:deliver\w*|deployed|deployment|production|accepted|ready for review|shipped)\b|اتسلم|تسليم|اتنشر|الإنتاج|الانتاج|المراجع",
}
_COMMAND = re.compile(r"^(traceability|تتبع)(?:\s*\(([a-z,]+)\))?\s*:\s*(?:\[([^\]\r\n]+)\]\s*)?(.*)$", re.I | re.S)
_PREFIX = re.compile(
    r"^(?:(?:what(?:'s| is)?|which|show(?: me)?|give me|how many|are|is|was|were|has|have|did|does|the|for|on|of|to|"
    r"confirmed|linked|associated|change|analysis|status|latest|results?|jira|github|test(?:ing|s)?|coverage|"
    r"impact|defects?|bugs?|retest|delivery|deployment|links?|prs?|pull requests?|commits?|code files?|"
    r"requirement|feature|هل|ايه|إيه|ما|هو|هي|حالة|نتيجة|نتايج|تأثير|تاثير|تغيير|تغطية|اختبارات|اختبار|"
    r"لو|عيوب|تسليم|على|عن|في|للمتطلب|متطلب|المتطلب|تم|الباج|العيب|بتاع|إعادة|اعادة|إغلاق|اتقفل|المرتبطة|روابط)\s+)+", re.I)
_SUFFIX = re.compile(
    r"\s+(?:requirement|feature|bug|defect|tests?|testing|test cases?|coverage|been|was|is|has|have|"
    r"passed|failed|tested|retested|delivered|deployed|accepted|ready|linked|fixed|affected|impact|"
    r"done in jira|اتعمل|اتقفل|اتجرب|اتختبر|اتسلم|اتنشر|اتصلح|نجح|فشل|مرتبط|مربوط|فيه|عليه|ليه|وضعه|جاهز|خلص|على|في Jira).*$", re.I)


@dataclass(frozen=True)
class Intent:
    term: str
    project: str | None
    arabic: bool
    topics: tuple

    def command(self):
        name = "تتبع" if self.arabic else "Traceability"
        return name + (f" ({','.join(self.topics)})" if self.topics else "")


def parse(request):
    if request.transcript or approval_id(request) is not None:
        return None
    text = request.question.strip()
    command = _COMMAND.fullmatch(text)
    if command:
        name, selected, project, term = command.groups()
        topics = tuple(t for t in _TOPICS if t in (selected or "").split(","))
        return Intent(term, project, name == "تتبع", topics)
    if request.added_to:
        return None
    # A source hint such as (Meetings + Jira + GitHub) is not a request
    # for SQL links. Keep exact meeting questions on their scoped route.
    from syntrace_ai.assistant.cross_source import meeting_intent
    if meeting_intent(text)[0] is not None:
        return None
    text = re.sub(r"[\u064b-\u065f]", "", text).replace("الـ", "").replace("ـ", "").strip(" ?؟!.")
    topics = tuple(k for k, pattern in _TOPICS.items() if re.search(pattern, text, re.I))
    if not topics:
        return None
    named = re.search(r"\brequirements?\b|متطلب|ريكوايرمنت", text, re.I)
    if not named:
        # Keep ordinary repository, sprint and issue queries in their original routes.
        if re.search(r"\b[A-Z][A-Z0-9_]+-\d+\b|\b(?:repo|repository|sprint|branch|ticket|author)\b|سبرنت|تذكرة", text, re.I):
            return None
        if not re.search(r"^(?:was|has|is|did|هل)\s+.+(?:tested|retested|delivered|deployed|ready for review|اتعمل|اتجرب|اتسلم|اتختبر|اتنشر|اتصلح|اتقفل.*retest)"
                         r"|(?:done.*(?:failed|فشل)|(?:bug|defect|عيب|باج).*(?:closed|اتقفل).*(?:retest|إعادة اختبار))"
                         r"|(?:coverage|change impact|test results|defects|delivery status) (?:of|for) "
                         r"|(?:تغطية|تأثير تغيير|اختبارات|حالة تسليم) ", text, re.I):
            return None
    if re.search(r"^(?:what is|define|explain|يعني ايه|ما معنى) (?:a |the )?(?:requirement|متطلب) (?:coverage|traceability|testing|تغطية)$", text, re.I):
        return None
    quoted = re.search(r"""["'“«‘]([^"'”»’]+)["'”»’]""", text)
    if quoted:
        term = quoted.group(1)
    else:
        term = _PREFIX.sub("", text + " ").strip()
        term = _SUFFIX.sub("", term).strip(" :،,")
        if re.fullmatch(r"(?:this|it|that|the|ده|دا|دي|هذا|دي اتسلمت|اتسلم|اتسلمت|اتجرب|اتنشر|اتختبر|اتصلح|tested|delivered|deployed|ready for review)", term, re.I):
            term = ""
    if re.fullmatch(r"(?:the )?(?:requirement|متطلب|المتطلب|العيب|الباج|تم اختبار|دي|ده)", term, re.I):
        term = ""
    return Intent(term, None, bool(re.search("[ء-ي]", text)), topics)
