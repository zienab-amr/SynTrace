"""Resolve dependent ticket clauses together, before splitting or calling a model."""
import re
from datetime import date
from . import people_read as people
from syntrace_ai.graph import query_engine as graph

_MONTHS = "يناير فبراير مارس أبريل مايو يونيو يوليو أغسطس سبتمبر أكتوبر نوفمبر ديسمبر".split()
_ISO = r"\d{4}-\d\d-\d\d(?:t\d\d:\d\d(?::\d\d)?(?:z|[+-]\d\d:\d\d))?"
_ROLE = (r"(?:who (?:had|held|owned|handled|was (?:handling|responsible for|in charge of|assigned to))|whose responsibility was"
         r"|whose ticket was|مين كان (?:ماسك|مسؤول عن)|meen kan masek)")
_TIME = r"(?:on|at|as of|(?:immediately |just )?before|يوم|في|قبل)"
_NOW = (r"(?:who (?:owns (?:it|that|the ticket)|has it|is (?:assigned|responsible|in charge|the (?:current )?(?:owner|assignee)))"
        r"(?: now| today| currently)?|(?:who|what) about now|now|مين (?:ماسكها|المسؤول)(?: دلوقتي)?|meen masekha delwa2ty)")
_FOLLOW = re.compile(
    r"(?:and |و ?|w )?(?:(?:on |at )?(?:what|which) (?:(?:was|is) (?:the )?)?(?:date|day|time)|when(?: exactly)?|"
    r"(?:give|tell|show|include)(?: me)? (?:the )?(?:handover |handoff |transfer |exact )?(?:day|date|time))"
    r"(?: (?:did )?(?:that happen|this happen|that occur|this occur|was that|was it|they (?:take over|took over|took charge|take charge|take it on|receive it|accept it)|of (?:(?:the|this|that) )?(?:transfer|handoff|switch|reassignment|change)))?(?: too)?"
    r"|(?:و ?)?(?:ده حصل |حصل ده )?(?:امتى|إمتى|متى)|(?:w )?(?:emta|emta da)")
_NAME = r"([^\W\d_]+(?:[-'’][^\W\d_]+)*(?: [^\W\d_]+){0,2}?)"
_HANDOFF = (
    ("from", rf"who (?:succeeded|replaced|took over from|followed) {_NAME}(?: on| for)? @"),
    ("from", rf"(?:on |for )?@,? who (?:succeeded|replaced|took over from|followed) {_NAME}"),
    ("from", rf"(?:who (?:took over|received|inherited|got|accepted|picked up)|مين (?:اللي )?استلم|meen (?:estalam|istalam)) @ (?:from|من|men) {_NAME}"),
    ("to", rf"who (?:handed|passed|transferred) @ (?:over )?to {_NAME}"),
    ("to", rf"who (?:owned|handled|had) @ (?:just |immediately )?before {_NAME}"),
)
_SEP = r"(?:[?.!,]+\s*|\s+(?=(?:and |و|w )))"


def _normalize(text):
    text = text.replace("؟", "?").replace("،", ",").translate(str.maketrans("٠١٢٣٤٥٦٧٨٩", "0123456789"))
    # One calendar parser for explicit tickets and conversational fragments.
    from .graph_plan import _MONTHS as english_months
    names = "|".join(english_months)
    def english(m):
        day, name, year = m.groups()
        try:
            return date(int(year), english_months.index(name)+1, int(day)).isoformat()
        except ValueError:
            return m[0]
    text = re.sub(rf"\b({names}) (\d{{1,2}}),? (\d{{4}})\b", r"\2 \1 \3", text)
    text = re.sub(rf"\b(\d{{1,2}}) ({names}) (\d{{4}})\b", english, text)
    def month(m):
        try:
            return date(int(m[3]), _MONTHS.index(m[2]) + 1, int(m[1])).isoformat()
        except ValueError:
            return m[0]
    return re.sub(r"\b(\d{1,2}) (" + "|".join(_MONTHS) + r") (\d{4})\b", month, text)


def _points(text):
    # The second clause inherits the role only when it specifies another time.
    m = re.fullmatch(rf"{_ROLE} @ ({_TIME}) ({_ISO})(.*)", text)
    if not m:
        prefix = re.fullmatch(rf"({_TIME}) ({_ISO}),? {_ROLE} @(.*)", text)
        if not prefix:
            return None
        m = prefix
    points = [dict(when="before" if m[1].endswith("before") or m[1] == "قبل" else "at", date=m[2])]
    if not m[3]:
        return points, False
    tail = re.sub(r"^[.,!? ]*(?:and |و ?|w )?", "", m[3])
    if re.fullmatch(_NOW, tail):
        return points, True
    second = re.fullmatch(rf"(?:(?:how|what) about )?(?:{_TIME} )?({_ISO})", tail)
    if second:
        points.append(dict(when="before" if re.search(r"\b(before|قبل) ", tail) else "at", date=second[1]))
    elif points[0]["when"] == "before" and re.fullmatch(r"at (?:that|the) (?:exact )?(?:moment|instant|time)", tail):
        points.append(dict(when="at", date=m[2]))
    else:
        return None
    return points, False


_TIMELINE = re.compile(
    r"(?:(?:show|list|give|display)(?: me)? )?(?:the )?(?:full |complete |entire )?"
    r"(?:(?:assignee|assignment|ownership|reassignment) (?:history|timeline|changes) (?:of|on|for) @"
    r"|(?:all )?(?:assignee|assignment|ownership) changes (?:of|on|for) @"
    r"|@(?:'s)? (?:assignee|assignment|ownership) (?:history|timeline))"
    r"(?: (?:with|including) (?:dates|times|timestamps|dates and times))?"
    r"|(?:اعرض |وريني )?(?:سجل|تاريخ) (?:تغييرات? |تغيير )?(?:المسؤول|التعيينات) (?:في |على |عن )?@(?: بالتواريخ)?")


def _timeline(card, rows, ar):
    """Return only recorded events, without inferring a missing transition."""
    if not rows or len(rows) > people._LIMIT:
        return None
    dates = [people._utc(row["at"]) for row in rows]
    created = people._utc(card.get("created"))
    if (not created or any(t is None or t < created for t in dates)
            or any(a <= b for a, b in zip(dates, dates[1:]))):
        return None
    if any(not row.get("from") or not row.get("to") for row in rows):
        return None
    heading = "تغييرات المسؤول المسجلة" if ar else "Recorded assignment changes"
    lines = [f'{card["key"]} · {heading}']
    for row in reversed(rows):
        lines.append(f'{row["at"]} · {row["from"]} → {row["to"]}')
    if (people._name(rows[0]["to"]) != people._name(card.get("assignee")) or
            any(people._name(a["from"]) != people._name(b["to"]) for a, b in zip(rows, rows[1:]))):
        lines.append("في فجوة في السجل." if ar else "The recorded history has a gap.")
    return lines


def handoff_event(text):
    """Extract a named assignment event only when the entire request fits."""
    stem = re.sub(_SEP + "(?:" + _FOLLOW.pattern + ")$", "", text)
    handoff = next(((side, m[1]) for side, pattern in _HANDOFF if (m := re.fullmatch(pattern, stem))), None)
    if handoff and re.search(r"\b(and|or|after|before|when|yesterday|today|in|during|on|why|at|from|last|without|if|في|يوم|امبارح|قبل|بعد)\b", handoff[1]):
        return None
    return handoff


def answer(text, key, ctx, ar):
    text = _normalize(text)
    handoff = handoff_event(text)
    timeline = _TIMELINE.fullmatch(text)
    points = _points(text)
    owner_comment = re.fullmatch(
        r"who (?:owns|is assigned to) @[?.!, ]+(?:and )?who (?:wrote|posted|left) (?:its|the) (?:last|latest|newest) (?:comment|note)", text)
    comment = re.fullmatch(
        r"(?:who (?:wrote|posted|left|added)|what was) (?:the )?(first|earliest|oldest|latest|last|newest) (?:comment|note|reply) (?:on|for) @"
        r"(?:[?.!, ]+(?:and )?(?:what (?:exactly )?did (?:it|they|he|she) (?:say|write)|who (?:wrote|posted|left) it))?", text)
    if not (points or handoff or owner_comment or comment or timeline):
        return None
    card = graph.people_snapshot(key, ctx)
    if not card or card["key"] != key or not card.get("url"):
        return None
    lines = []
    if points or handoff or timeline:
        rows = graph.get_assignment_history(key, ctx, limit=people._LIMIT+1)
        if timeline:
            lines = _timeline(card, rows, ar)
            if not lines:
                return None
        elif handoff:
            side, name = handoff
            event = people._history(card, ctx, None, name, side, ar, rows=rows)
            if not any(people._name(r[side]) == people._name(name) for r in rows) and not ar:
                event = f"I can't verify a matching handoff or its date from the recorded history of {key}."
            lines.append(event)
        else:
            for at in points[0]:
                lines.append(people._history(card, ctx, at, None, None, ar, rows=rows))
    if owner_comment or (points and points[1]):
        label = "المسؤول الحالي" if ar else "Current assignee"
        lines.append(f'{key} · {label}: {card["assignee"]}')
    if comment or owner_comment:
        first = comment and comment[1] in ("first", "earliest", "oldest")
        if first:
            earliest = graph.first_comments(key, ctx)
            card = dict(card, latest=earliest)
        author_only = bool(comment and text.startswith("who ") and text.endswith("@"))
        detail = people.latest_lines(card, False, ar, first=bool(first), author_only=author_only)
        if not detail:
            return None
        lines.extend(detail)
    return dict(status="ok", source="graph_query", answer="\n".join(lines),
                links=[dict(key=key, url=card["url"])])
