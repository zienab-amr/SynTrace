"""Conservative comparison of scoped evidence, without inventing agreement."""
import re
from decimal import Decimal


_QUANTITY = re.compile(
    r"(?<![\w.,+-])(?:(?P<currency>EUR|USD|GBP|EGP|€|£|\$)\s*(?P<money>\d+(?:\.\d+)?)"
    r"|(?P<number>\d+(?:\.\d+)?)\s*(?P<unit>EUR|USD|GBP|EGP|KB|MB|GB|TB|ms|seconds?|minutes?|hours?|"
    r"يورو|دولار|جنيه|ميجابايت|%))(?![\w])", re.I)
_UNIT = {"€": "EUR", "يورو": "EUR", "£": "GBP", "دولار": "USD", "ميجابايت": "MB",
         "second": "second", "hour": "hour", "minute": "minute", "ms": "ms", "seconds": "second", "minutes": "minute", "hours": "hour"}
_METRICS = {
    "upload": r"\bupload\w*\b|رفع الملفات",
    "transfer": r"\btransfer\w*\b|تحويل",
    "latency": r"\blatency\b|زمن الاستجابة",
    "download": r"\bdownload\w*\b|تنزيل",
    "fee": r"\bfees?\b|رسوم",
}
_PERIODS = (r"daily|per day|يومي", r"weekly|per week|اسبوعي", r"monthly|per month|شهري",
            r"per (?:transaction|transfer)|لكل عملية")


def quantity(text):
    matches = list(_QUANTITY.finditer(text))
    if len(matches) != 1 or re.search(r"\b(?:about|roughly|proposed|previous|instead|old|formerly|"
                                     r"below|above|changed from|reject\w*)\b|تقريبا|مقترح|سابق|[<>]", text, re.I):
        return None
    match = matches[0]
    if re.search(r"\d", text[:match.start()] + text[match.end():]):
        return None
    unit = match["unit"] or match["currency"]
    if unit.lower() in ("mb", "gb", "kb", "tb") and unit.endswith("b"):
        return None  # bits vs bytes
    unit = _UNIT.get(unit.lower(), unit.upper())
    metrics = {k for k, pattern in _METRICS.items() if re.search(pattern, text, re.I)}
    periods = {i for i, pattern in enumerate(_PERIODS) if re.search(pattern, text, re.I)}
    if len(metrics) != 1 or len(periods) > 1:
        return None
    return Decimal(match["number"] or match["money"]), unit, metrics, periods


def difference(left, right):
    if _UNCERTAIN.search(left + " " + right):
        return None
    a, b = quantity(left), quantity(right)
    if not a or not b or a[1:3] != b[1:3] or (a[3] and b[3] and a[3] != b[3]):
        return None
    return a[0], b[0], a[1], a[3] != b[3]


def numeric_text(pair, ar):
    observed, reference, unit, period_missing = pair
    gap = abs(observed - reference)
    if ar:
        line = f"بند الاجتماع: {reference} {unit}. تعليق Jira: {observed} {unit}. الفرق العددي {gap} {unit}."
        return line + (" فترة القياس مش محددة في المصدرين، فالمقارنة محتاجة تأكيد." if period_missing else
                       " المقارنة بين القيم المكتوبة فقط، والتنفيذ الفعلي محتاج تحقق.")
    line = f"Meeting item: {reference} {unit}. Jira comment: {observed} {unit}. Numeric difference: {gap} {unit}."
    return line + (" Confirm the time basis before treating this as a conflict." if period_missing else
                   " These are recorded values. Verify the enforced value separately.")


_OPPOSITES = (
    (r"blocked|paused|suspended|on hold|disabled", r"unblocked|drained|resumed|enabled|cleared"),
    (r"approved|accepted|authorized", r"rejected|declined|denied"),
    (r"open|reopened|unresolved", r"closed|resolved"),
)
_UNCERTAIN = re.compile(r"\b(?:no|not|never|without|if|unless|might|maybe|cannot|could|shouldn't|isn't|wasn't|مش|ليس|لا|لم|لن)\b|\?", re.I)
_STOP = set("from that this were with then they before after which there have been into just here said decision client user team meeting ticket issue".split())


def assessment(comments, items, ar):
    """Only compare a unique, short pair. A plan is not evidence of execution."""
    unknown = ("المصدرين مش كفاية لتأكيد الاتفاق أو التعارض." if ar else
               "The evidence does not establish agreement or a contradiction.")
    if len(comments) != 1 or len(items) != 1:
        return unknown
    left, right = (" ".join((v.get("text") or "").split()) for v in (comments[0], items[0]))
    if not left or not right or max(len(left), len(right)) > 350:
        return unknown
    numeric = difference(left, right)
    if numeric:
        return numeric_text(numeric, ar)
    left, right = left.casefold(), right.casefold()
    if left == right:
        return "النص متطابق في المصدرين." if ar else "Both sources contain the same statement."
    if _UNCERTAIN.search(left + " " + right):
        return unknown
    def words(s):
        return set(re.findall(r"\b[a-z]{4,}\b", s)) - _STOP
    shared = words(left) & words(right)
    if not shared:
        return unknown
    for first, second in _OPPOSITES:
        def states(s):
            return {m[0] for m in re.finditer(rf"\b(?:{first}|{second})\b", s)}
        a, b = states(left), states(right)
        if len(a) != 1 or len(b) != 1:
            continue
        x, y = next(iter(a)), next(iter(b))
        if bool(re.fullmatch(first, x)) == bool(re.fullmatch(first, y)):
            continue
        if ar:
            return f"في اختلاف محتمل بين «{x}» و«{y}». التوقيت مختلف أو القرار ممكن يكون لسه ما اتنفذش."
        return (f'Possible discrepancy between “{x}” and “{y}”. '
                'The sources may refer to different times or a decision versus an observed state.')
    return unknown
