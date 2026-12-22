"""Scoped Jira people and assignment-time reads. Only full intents bypass planning."""
import re
from datetime import datetime, timezone

from syntrace_ai.graph import query_engine as graph


# Match roles independently of the ticket key or the person named in a handoff.
_OWNER = r"(?:the )?(?:current )?(?:ticket )?(?:owner|assignee|person assigned)"
_LAST = r"(?:the |its )?(?:last|latest|newest|most recent)"
_AUTHOR = rf"(?:{_LAST} (?:commenter|comment author)|(?:the )?author of {_LAST} comment)"
_COMMENT = re.compile(
    rf"(?:who (?:wrote|posted|made|left|added) {_LAST} (?:comment|note) (?:on|for) @"
    rf"|who (?:commented|replied) (?:last on @|on @ last)"
    rf"|who (?:is|was) {_AUTHOR} (?:on|for) @"
    rf"|what did {_LAST} commenter on @ (?:say|write)"
    rf"|(?:show|give|read|tell)(?: me)? {_LAST} comment (?:on|for) @)"
    r"(?:[,?]? (?:and )?(?:what did they (?:say|write)|include (?:the )?(?:author|text)))?"
    r"|(?:مين|من) (?:اللي )?(?:كتب |ساب |صاحب )?(?:آخر|اخر) (?:تعليق|كومنت|comment) (?:على|علي|في) @"
    r"(?:,? (?:و)? ?(?:كان )?(?:بيقول|قال|كتب) (?:ايه|إيه))?"
    r"|(?:meen|min) (?:elly |eli )?(?:katab|sab|sa7eb) (?:akher|a5er|akhr) (?:comment|ta3lee2) (?:3ala|3la|on) @")
_COMPARE = re.compile(
    rf"is {_OWNER} (?:of|on|for) @ (?:also )?{_AUTHOR}"
    rf"|did {_OWNER} (?:to|on|of|for) @ (?:write|leave|post) {_LAST} comment"
    rf"|are (?:{_OWNER} (?:of|on) @ and {_AUTHOR}|{_OWNER} and {_AUTHOR} (?:of|on|for) @)"
    r" (?:the )?same (?:person|user)(?:[.?] (?:give|show|list) (?:both|their) names)?"
    r"|(?:هل )?(?:المسؤول عن|اللي ماسك) @ هو (?:اللي كتب|صاحب) (?:آخر|اخر) (?:تعليق|كومنت)")
_TWO = re.compile(
    r"(?:do @ and @ (?:have|share) (?:the )?same (?:owner|assignee)"
    r"|are @ and @ (?:both )?(?:assigned to|owned by) (?:the )?same (?:person|user)"
    r"|(?:who (?:owns|is assigned to|is responsible for)|compare (?:the )?(?:assignees|owners) of) @ and @(?: respectively)?"
    r"|(?:هل )?@ و ?@ (?:مع نفس الشخص|ليهم نفس المسؤول))")
_WHEN = r"(?:[,?\.]? (?:and )?(?:when(?: did (?:that|it) happen)?|(?:on )?what date|give the date of (?:that|the) (?:handoff|transfer))| و ?(?:إمتى|امتى|متى))?"
_PERSON = r"(?P<name>[^\W\d_]+(?:[-'’][^\W\d_]+)*(?: [^\W\d_]+){0,3}?)"
_FROM = re.compile(
    rf"(?:who (?:took over|got|received|inherited) @ from |(?:مين|من) (?:اللي )?(?:استلم|اخد|أخذ) @ من ){_PERSON}{_WHEN}")
_TO = re.compile(
    rf"(?:who (?:was (?:assigned to|responsible for)|owned|handled) @ (?:immediately |right )?before {_PERSON}"
    rf"|who did (?P<recipient>[^\W\d_]+(?: [^\W\d_]+){{0,3}}?) take over @ from){_WHEN}")
_AT = re.compile(
    r"(?:who (?:owned|handled|was (?:handling|assigned to|responsible for)) @|whose ticket was @"
    r"|(?:مين|من) كان (?:ماسك|مسؤول عن|المسؤول عن) @|(?:meen|min) kan masek @)"
    r" (?P<when>on|at|as of|before|يوم|في|قبل) (?P<date>\d{4}-\d{2}-\d{2}(?:t\d{2}:\d{2}(?::\d{2})?(?:z|[+-]\d{2}:\d{2}))?)")
_LIMIT = 100


def _utc(raw):
    try:
        t = datetime.fromisoformat(str(raw).replace("z", "+00:00").replace("Z", "+00:00"))
        return t.astimezone(timezone.utc) if t.tzinfo else None
    except (ValueError, OverflowError):
        return None


def _name(value):
    return " ".join((value or "").casefold().split())


def _history(card, ctx, at, name, side, ar, rows=None):
    key = card["key"]
    unknown = (f"سجل {key} مش كافي لتحديد المسؤول بدقة." if ar else
               f"I can't verify that assignment from the recorded history of {key}.")
    if rows is None:
        rows = graph.get_assignment_history(key, ctx, limit=_LIMIT + 1)
    if not rows or len(rows) > _LIMIT:
        return unknown
    times = [_utc(r["at"]) for r in rows]
    if any(t is None for t in times) or any(a <= b for a, b in zip(times, times[1:])):
        return unknown
    if not at:
        hits = [r for r in rows if _name(r[side]) == _name(name)]
        # A possible cross-script match is a lead, never proof of account identity.
        if not hits and ar and re.fullmatch(r"[\u0621-\u064a]+", name or ""):
            from syntrace_ai.meetings.text import name_in
            candidates = {r[side] for r in rows if re.fullmatch("[A-Za-z]{3,}", r[side] or "")
                          and name_in(r[side], name)}
            if len(candidates) == 1:
                candidate = next(iter(candidates))
                matches = [r for r in rows if r[side] == candidate]
                if len(matches) == 1 and _name(matches[0]["from"]) != _name(matches[0]["to"]):
                    event = matches[0]
                    return (f'لو تقصد {candidate}، {key} اتنقلت من {event["from"]} '
                            f'إلى {event["to"]} في {event["at"]}.')
        if len(hits) != 1:
            return unknown
        r = hits[0]
        if _name(r["from"]) == _name(r["to"]):
            return unknown
        if ar:
            return f'{key} اتنقلت من {r["from"]} إلى {r["to"]} في {r["at"]}.'
        return f'{key} changed from {r["from"]} to {r["to"]} on {r["at"]}.'

    raw = at["date"]
    day = len(raw) == 10
    point = _utc(raw + "T00:00:00Z" if day else raw)
    created = _utc(card.get("created"))
    before = at["when"] in ("before", "قبل")
    if (not point or not created or point < created or point > datetime.now(timezone.utc)
            or (before and point == created) or times[-1] < created):
        return unknown
    if day and not before and any(t.date() == point.date() for t in times):
        return ("المسؤول اتغير في اليوم ده. حدّد الساعة بتوقيت UTC." if ar else
                "The assignee changed that day. Please specify a time in UTC.")
    if (_name(rows[0]["to"]) != _name(card.get("assignee")) or
            any(_name(a["from"]) != _name(b["to"]) for a, b in zip(rows, rows[1:]))):
        return unknown
    owner = card["assignee"]
    for t, r in zip(times, rows):
        if t < point or (t == point and not before):
            break
        owner = r["from"]
    label = ("قبل" if before else "في") if ar else ("immediately before" if before else "at")
    title = "المسؤول" if ar else "Assignee"
    timestamp = point.isoformat() if not day else f"{raw} UTC"
    return f"{key} · {title} {label} {timestamp}: {owner}"


def _compare(left, right, ar):
    if not all(isinstance(value, str) and value.strip() for value in (left, right)):
        return "مش قادر أتأكد من هوية الحسابين." if ar else "I can't verify both accounts."
    if ar:
        return "نفس حساب Jira." if left == right else "حسابين مختلفين في Jira."
    return "Same Jira account." if left == right else "Different Jira accounts."


def latest_lines(card, compare, arabic, *, first=False, author_only=False):
    key = card["key"]
    title = "المسؤول الحالي" if arabic else "Current assignee"
    owners = [f'{key} · {title}: {card["assignee"]}']
    latest = card["latest"]
    lines = owners if compare else []
    if not latest:
        lines.append(f"مفيش تعليقات مسجلة على {key}." if arabic else f"No comments recorded on {key}.")
    elif not latest[0]["created"] or (len(latest) > 1 and latest[0]["created"] == latest[1]["created"]):
        if first:
            lines.append("مش واضح أنهي تعليق هو الأول." if arabic else "I can't determine which comment is first.")
        else:
            lines.append("مش واضح أنهي تعليق هو الأخير." if arabic else "I can't determine which comment is latest.")
    else:
        comment = latest[0]
        author = comment["author"] or ("غير معروف" if arabic else "unknown")
        label = "آخر تعليق" if arabic else "Latest comment"
        if first:
            label = "أول تعليق" if arabic else "First comment"
        detail = f'{key} · {label} · {comment["created"]} · {author}'
        if compare:
            lines.insert(0, _compare(card["account"], comment["account"], arabic))
        elif not author_only:
            body = " ".join((comment["text"] or "").split())
            if not body or len(body) > 1500:
                return None
            detail += f': “{body}”'
        lines.append(detail)
    return lines


def answer(text, keys, ctx, arabic):
    if len(keys) not in (1, 2) or len(keys) != len(set(keys)):
        return None
    text = re.sub(r"^(?:(?:can|could|would) you (?:tell me )?|please |ممكن (?:تقولي )?)", "", text)
    text = text.replace("،", ",").replace("؟", "?")
    text = re.sub(r"^(?:who's|whos) ", "who is ", text)
    text = re.sub(r"\b(?:issue|ticket|task) @", "@", text)
    text = re.sub(r"\b(?:التذكرة|تذكرة|التاسك) @", "@", text)
    if len(keys) == 2:
        if not _TWO.fullmatch(text):
            return None
    else:
        at = _AT.fullmatch(text)
        source, dest = _FROM.fullmatch(text), _TO.fullmatch(text)
        compare = _COMPARE.fullmatch(text)
        if not (at or source or dest or compare or _COMMENT.fullmatch(text)):
            return None
    cards = [graph.people_snapshot(k, ctx) for k in keys]
    if not all(cards):
        return None
    card = cards[0]
    key = keys[0]
    title = "المسؤول" if arabic else "Assignee"
    owners = [f'{c["key"]} · {title}: {c["assignee"]}' for c in cards]
    if len(keys) == 2:
        lines = owners
        if not text.startswith("who "):
            lines.insert(0, _compare(card["account"], cards[1]["account"], arabic))
    elif at or source or dest:
        name = None
        if source:
            name = source["name"]
        elif dest:
            name = dest["name"] or dest["recipient"]
        lines = [_history(card, ctx, at, name, "from" if source else "to", arabic)]
    else:
        lines = latest_lines(card, compare, arabic)
        if not lines:
            return None
    return dict(status="ok", source="graph_query", answer="\n".join(lines),
                links=[dict(key=c["key"], url=c["url"]) for c in cards])
