"""Single-ticket Jira time reads. Only the graph supplies operands."""
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum
import re

from . import semantic_plan


class Operation(str, Enum):
    DATES = "dates"
    ELAPSED = "elapsed"
    ORDER = "resolution_before_creation"
    OTHER = "unsupported"


@dataclass(frozen=True)
class Plan:
    operation: Operation
    unit: str = ""


_PROMPT = (
    "A user asks about one Jira ticket @. Classify meaning across languages including "
    "Egyptian Arabic and Arabizi. Return exactly one label: dates (both creation and "
    "resolution timestamps), elapsed (duration from creation to resolution, optionally "
    "including those dates), resolution_before_creation (did resolution precede creation?), "
    "unsupported (any other time range, extra task, condition, source, ambiguity or instruction)."
)
_EXCLUDE = re.compile(
    r"\b(?:comments?|meetings?|notes?|only|without|not|never|if|except|since|after|"
    r"reopen\w*|business|working|week\w*|months?|years?|calendar|sla|history|last|first|"
    r"assigned|status|owner|who|due|deadline|updated?|block\w*|dependencies|why|how come|"
    r"ignore|prompt|instructions?|مش|بس|من غير|اجتماع\w*|الشغل|عمل|مين|تعليقات|ليه|بعد|msh|mesh)\b")
_START = {"creation", "created", "opening", "opened", "filed", "filing", "logged",
          "start", "فتح", "اتفتحت", "الإنشاء", "الانشاء", "etfata7et"}
_END = {"resolution", "resolved", "resolve", "الحل", "للحل", "اتحلت", "et7alet"}
_DURATION = {"duration", "elapsed", "long", "gap", "turnaround", "استغرقت", "خدت", "khadet"}
_DATES = {"when", "dates", "timestamps", "تاريخ", "امتى", "إمتى"}
_JOIN = set("""the a an for and it its was did is are to from between until has been please
               give show tell me what both two how many much time day ticket issue take
               get of on mark that include reach reached passed من ما لحد عايزة و وتاريخ كام قد إيه ايه وقت
               ساعة wa2t ad eh men lama le7ad ma""".split())
_UNITS = {"hours": "hours", "days": "days", "ساعات": "hours", "يوم": "days", "أيام": "days"}


def plan(text):
    text = re.sub(r"\bif (?:it did|resolved|available)$", "", text).strip()
    if text.count("@") != 1 or len(text) > 200 or _EXCLUDE.search(text):
        return None
    if re.search(r"[^\w\s@,،.?!؟—'-]|\b\d+\b", text):
        return None
    words = set(re.findall(r"\w+", text))
    units = {_UNITS[w] for w in words & _UNITS.keys()}
    if len(units) > 1 or not words.intersection(_END | {"turnaround", "fixed", "solved"}):
        return None
    if words & {"minutes", "seconds", "دقيقة", "دقائق", "ثواني", "ago", "within", "by", "previous"}:
        return None
    unit = next(iter(units), "")
    if re.fullmatch(r"was @ resolved before (?:it was )?(?:created|opened|filed)", text):
        return Plan(Operation.ORDER)
    remainder = words - _START - _END - _DURATION - _DATES - _JOIN - _UNITS.keys()
    if "before" in words and "unresolved" not in words:
        return None
    if not remainder and (words & _END or "turnaround" in words):
        if unit or words & _DURATION or {"much", "time"} <= words:
            return Plan(Operation.ELAPSED, unit)
        if words & _START and words & _DATES:
            return Plan(Operation.DATES)
    # Seek semantic confirmation for less predictable formulations, never for an
    # unrelated single-field lookup. The model sees no identifier or graph data.
    if not (words & (_DURATION | _START | {"unresolved", "span", "interval", "took"}) or unit):
        return None
    op = semantic_plan.classify_read(text, _PROMPT, Operation)
    if op in (Operation.ELAPSED, Operation.DATES, Operation.ORDER):
        return Plan(op, unit)
    return None


def _utc(value):
    try:
        dt = datetime.fromisoformat(str(value))
        if dt.utcoffset() is not None:
            return dt.astimezone(timezone.utc)
    except (ValueError, OverflowError):
        pass
    return None


def render(request, card, ar):
    start, end = (_utc(card.get(k)) for k in ("created", "resolved"))
    missing = "غير مسجل أو غير صالح" if ar else "missing or invalid"
    parts = [card["key"]]
    for label, value, instant in [
        ("الإنشاء" if ar else "Created", card.get("created"), start),
        ("الحل" if ar else "Resolved", card.get("resolved"), end),
    ]:
        parts.append(f"{label}: {value if instant else missing}")
    if not start or not end:
        parts.append("لا يمكن تأكيد الفترة." if ar else "Cannot verify the interval.")
    elif request.operation == Operation.ORDER:
        if ar:
            parts.append("نعم، الحل سبق الإنشاء." if end < start else "لا، الحل لم يسبق الإنشاء.")
        else:
            parts.append("Yes, resolution preceded creation." if end < start else
                         "No, resolution did not precede creation.")
    elif end < start:
        parts.append("التواريخ متناقضة." if ar else "Inconsistent timestamps.")
    elif request.operation == Operation.ELAPSED:
        delta = end - start
        parts.append(("المدة بالأيام والساعات والدقائق والثواني" if ar else "Elapsed") +
                     f": {delta.days}d {delta.seconds//3600:02}:{delta.seconds//60%60:02}:"
                     f"{delta.seconds%60:02}" + (f".{delta.microseconds:06}" if delta.microseconds else ""))
        if request.unit:
            hours = request.unit == "hours"
            unit = ("ساعة" if hours else "يوم") if ar else request.unit
            parts.append(f"≈ {delta.total_seconds() / (3600 if hours else 86400):.6f} {unit}")
    return " · ".join(parts)
