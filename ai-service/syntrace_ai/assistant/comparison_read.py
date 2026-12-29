"""Compare scoped Jira timestamps and follow explicit DEPENDS links."""
from enum import Enum
import re

from syntrace_ai.graph import query_engine as graph
from . import cancel, semantic_plan
from .temporal_plan import _utc


class Read(str, Enum):
    EARLY = "earliest_creation"
    LATE = "latest_creation"
    FIRST = "earliest_resolution"
    LAST = "latest_resolution"
    SHORT = "shortest_elapsed"
    LONG = "longest_elapsed"
    PATH = "forward_depends"
    OTHER = "unsupported"


_PROMPT = (
    "Classify one English, Egyptian Arabic or Arabizi question. @ denotes a ticket. "
    "Reply only with earliest_creation, latest_creation, earliest_resolution, "
    "latest_resolution, shortest_elapsed, longest_elapsed, forward_depends "
    "(a directed chain of DEPENDS links from first to second, not blocking), or "
    "unsupported for ambiguity, extra instructions, conditions, other fields or tasks. "
    "Elapsed means creation to resolution, distinct from order of resolution."
)
_TIME = re.compile(r"\b(?:resolv\w*|resolution|creat\w*|open\w*|filed|logged|fixed|"
                   r"اتحلت|اتفتحت|اتعملت|وقت|استغرقت|et7alet|etfata7et|wa2t|turnaround)\b")
_RANK = re.compile(r"\b(?:first|last|earli\w*|later|latest|longer|longest|shorter|shortest|"
                   r"fast\w*|quick\w*|slow\w*|less|more|sooner|least|most|oldest|newest|"
                   r"الأول|الاول|أول|أولا|أطول|أسرع|قبل|آخر|أقل|awel|atwal|asra3|abl)\b")
_DENY = re.compile(r"\b(?:meeting\w*|comments?|notes?|transcript|github|commits?|block\w*|"
                   r"owners?|status|assigned|assignee|business|working|reopen\w*|"
                   r"excluding|without|except|only|ignore|not|never|if|before|after|since|"
                   r"why|how much|by how|difference|gap|history|updated|deadline|due|"
                   r"اجتماع\w*|مش|غير|بس|بعد|مين ماسك|تعليقات|ليه|msh|mesh)\b")
_DEP = re.compile(r"\b(?:depends?|dependencies|dependency|بيعتمد|بتعتمد)\b")
_CHAIN = re.compile(r"\b(?:chain|path|route|trace|indirect\w*|through|via|سلسلة|طريق|وسيط\w*)\b")


# Normalize independent slots, not whole questions. Leave unrecognized
# words intact so qualifiers cannot silently disappear during classification.
_ALIASES = {
    "created": "opened logged filed creation اتفتحت اتعملت etfata7et etfatahet etfata7it itfata7et",
    "resolved": "resolution اتحلت et7alet et7allet it7alet et7alit",
    "earlier": "earliest sooner الأول الاول أولا أول awel awal awwel elawel",
    "later": "latest آخر اخر a5er akher",
    "which": "مين أنهي انهي meen min anhi anhy",
    "one": "واحدة wa7da wa7dah",
    "or": "ولا wala",
    "and": "و w",
    "the": "el al",
    "them": "فيهم fehom feehom",
    "between": "بين ben",
    "time": "وقت wa2t",
    "longer": "أطول اطول atwal",
    "shorter": "أقل اقل a2al",
    "took": "خدت استغرقت khadet",
}
_CANONICAL = {token: slot for slot, terms in _ALIASES.items() for token in terms.split()}
_ENDPOINT = re.compile(r"\b(?:endpoints?|two ends|start and end|الطرفين|طرفين)\b")
_ROUTE = re.compile(
    r"(?:(?:could|would|can) you )?(?:please )?"
    r"(?:(?:show|trace|find|list|follow|map|give|display)(?: me)?|is there|does there exist) "
    r"(?:(?:a|the|any) )?(?:dependency (?:chain|route|path)|(?:chain|path|route) of dependencies) "
    r"(?P<direction>from @ to @|to @ from @)")


def _normalize(text):
    return re.sub(r"\w+", lambda m: _CANONICAL.get(m[0], m[0]), text.lower())


def _time(text):
    normalized = _normalize(text)
    return (_TIME.search(text) or _TIME.search(normalized)) and _RANK.search(normalized)


def followup(question, turns, pattern):
    """Use only explicit subjects in the immediately preceding authorized topic."""
    if not turns:
        return None
    text = question.lower()
    if not _time(text) or _DENY.search(text):
        return None
    current = pattern.findall(question.upper())
    if len(current) > 1:
        return None
    for _, previous, _, visible in reversed(turns[-3:]):
        if "[unavailable ticket]" in previous:
            return None
        keys = list(dict.fromkeys(pattern.findall(previous.upper())))
        if not keys and _time(previous.lower()):
            continue
        if not keys or not set(keys).issubset(visible):
            return None
        if current:
            if len(keys) == 1 and keys != current:
                return re.sub(r"\b(?:it|that ticket|دي)\b", keys[0], question, count=1, flags=re.I)
            return None
        endpoints = (len(keys) == 2 and _DEP.search(previous.lower())
                     and _ENDPOINT.search(text))
        if 2 <= len(keys) <= 4 and (_time(previous.lower()) or endpoints):
            subject = _ENDPOINT.sub("tickets", question.lower()) if endpoints else question
            return subject.rstrip(" ?؟.") + " (" + ", ".join(keys) + ")?"
        return None
    return None


def choose(text):
    if len(text) > 220 or _DENY.search(text) or re.search(r"\b\d+\b|[;:/\n]", text):
        return None
    if _DEP.search(text) and _CHAIN.search(text):
        if _ROUTE.fullmatch(text):
            return Read.PATH
        if "to @ from @" in text:
            return None
        if re.search(r"\b(?:between|reverse|all|exactly|shortest|on which|by|directly|from @ back)\b", text):
            return None
        if re.fullmatch(r"(?:(?:show|trace|explain) how |does |can )?@ (?:indirectly )?"
                        r"depends? on @(?: (?:through|via) (?:other|intermediate) (?:tickets|issues))?", text):
            return Read.PATH
        op = semantic_plan.classify_read(text, _PROMPT, Read)
        return op if op == Read.PATH else None
    if not _time(text) or _DEP.search(text):
        return None
    # Parse explicit field/order pairs. Delegate other paraphrases to a bounded classifier.
    normalized = _normalize(text)
    words = set(re.findall(r"\w+", normalized))
    common = set(("which of was were is the one tickets ticket issue issues or and out between did get "
                  "got has been reached reach compare with please those these them two in طب تذكرة").split())
    duration = words & {"longer", "longest", "less", "shorter", "shortest", "more", "least", "most"}
    if (len(duration) == 1 and (words & {"resolve", "resolved"} or {"took", "time"} <= words) and
            not words - common - duration - {"time", "take", "took", "needed", "to", "resolve", "resolved", "for"}):
        return Read.LONG if duration & {"longer", "longest", "more", "most"} else Read.SHORT
    fields = words & {"created", "resolved"}
    order = words & {"first", "last", "earlier", "later"}
    if len(fields) == len(order) == 1 and not words - common - fields - order:
        early = bool(order & {"first", "earlier"})
        if "resolved" in fields:
            return Read.FIRST if early else Read.LAST
        return Read.EARLY if early else Read.LATE
    op = semantic_plan.classify_read(normalized, _PROMPT, Read)
    return op if op not in (Read.PATH, Read.OTHER) else None


def _result(cards, text, partial=False):
    return dict(status="ok", source="partial" if partial else "graph_query", answer=text,
                links=[dict(key=c["key"], url=c["url"]) for c in cards])


def _unknown(ar):
    return _result([], "تعذر التحقق من كل الأدلة المطلوبة." if ar else
                   "I can't verify all the requested evidence in your scope.", True)


def _card(key, ctx):
    cancel.check()
    c = graph.get_workitem_card(key, ctx)
    if (c and c.get("key") == key and c.get("url") and not c.get("restricted")
            and not c.get("incomplete") and c.get("project") in ctx.allowed_projects):
        return c


def _chain(keys, ctx, ar, indirect):
    start, target = keys
    queue = [(start,)]
    seen = {start}
    incomplete = False
    for depth in range(5):
        following = []
        for path in queue:
            cancel.check()
            rows = graph.get_all_relations(path[-1], ctx)
            if rows is None or len(rows) >= graph.MAX_RESULTS:
                return _unknown(ar)
            for row in rows:
                if row.get("relation") not in ("DEPENDS", "DEPENDS_ON") or row.get("outgoing") is False:
                    continue
                k = row.get("key")
                if (row.get("outgoing") is not True or not k or row.get("restricted") or
                        row.get("incomplete") or k.rsplit("-", 1)[0] not in ctx.allowed_projects):
                    incomplete = True
                    continue
                if k in seen:
                    continue
                if k == target and indirect and depth == 0:
                    continue
                if k == target:
                    route = path + (k,)
                    cards = [_card(node, ctx) for node in route]
                    if not all(cards):
                        return _unknown(ar)
                    label = "يعتمد على" if ar else "depends on"
                    return _result(cards, "\n".join(f"{a} {label} {b}." for a,b in zip(route, route[1:])))
                if len(seen) >= 40:
                    return _unknown(ar)
                seen.add(k)
                following.append(path + (k,))
        queue = following
        if not queue:
            break
    cards = [_card(k, ctx) for k in keys]
    if incomplete or not all(cards):
        return _unknown(ar)
    qualifier = "indirect " if indirect else ""
    prefix = "غير مباشر " if indirect else ""
    return _result(cards, f"لا يوجد مسار اعتماد {prefix}مسجل من {start} إلى {target} في حدود ٥ خطوات." if ar else
                   f"No recorded {qualifier}DEPENDS path from {start} to {target} within 5 hops.")


def answer(question, ctx, pattern, ar):
    keys = pattern.findall(question.upper())
    if not 2 <= len(keys) <= 4 or len(set(keys)) != len(keys) or "@" in question:
        return None
    if any(k.rsplit("-", 1)[0] not in ctx.allowed_projects for k in keys):
        return None
    text = pattern.sub("@", question.upper()).lower().strip(" ?؟!.")
    op = choose(text)
    if op is None:
        # Never reinterpret an explicit DEPENDS traversal as a BLOCKS search.
        if (re.search(r"\b(?:depends?|dependencies|dependency)\b", text) and _CHAIN.search(text) and not _DENY.search(text)
                and len(keys) == 2 and not re.search(r"\b(?:blocking|blockers?|blocks?)\b", text)):
            return _unknown(ar)
        return None
    if op == Read.PATH:
        route = _ROUTE.fullmatch(text)
        if route and route["direction"].startswith("to "):
            keys.reverse()
        indirect = bool(re.search(r"indirect|through other|وسيط", text))
        return _chain(keys, ctx, ar, indirect) if len(keys) == 2 else None
    cards = [_card(k, ctx) for k in keys]
    if not all(cards):
        return _unknown(ar)
    values, evidence = {}, []
    for card in cards:
        k = card["key"]
        a,b = (_utc(card.get(f)) for f in ("created","resolved"))
        if op in (Read.EARLY, Read.LATE):
            value = a
        elif op in (Read.FIRST, Read.LAST):
            value = b
        else:
            value = b-a if a and b and b>=a else None
        if value is None:
            return _result(cards, (f"المقارنة غير مؤكدة. تاريخ ناقص أو غير صالح في {k}." if ar else
                                   f"Cannot rank these tickets. Missing or invalid timestamp for {k}."), True)
        values[k] = value
        evidence.append(f"{k} · {value}")
    best = max if op in (Read.LATE, Read.LAST, Read.LONG) else min
    extreme = best(values.values())
    winners = ", ".join(k for k,v in values.items() if v == extreme)
    labels = {Read.EARLY:"الأسبق إنشاءً", Read.LATE:"الأحدث إنشاءً", Read.FIRST:"الأسبق حلًا",
              Read.LAST:"الأحدث حلًا", Read.SHORT:"أقصر مدة للحل", Read.LONG:"أطول مدة للحل"}
    label = labels[op] if ar else op.value.replace("_"," ").capitalize()
    return _result(cards, "\n".join([f"{label}: {winners}", *evidence]))
