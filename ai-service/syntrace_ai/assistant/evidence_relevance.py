"""Check approved meeting passages at claim level, before attaching a citation."""
import re
from .semantic_plan import normalized

_FIELDS = {
    "owner": r"\b(?:assignees?|owners?|owns|assigned(?: to)?|responsible for|responsibility for|in charge of|accountable for|مسئولية|مسؤولية|ماسك(?:ها)?|(?:ال)?مس[ؤئ]ول(?:ة)?)\b",
    "decision": r"\b(?:approv\w*|decid\w*|decision|agreed|authorized|وافق\w*|اتوافق|اتقرر|قرار)\b",
    "blocker": r"\b(?:blocks?|blocked|blocking|blockers?|prerequisites?|dependencies|depends on|holding up|in the way|waiting for)\b|معطل|موقف|بيعطل",
    "deadline": r"\b(?:deadline|due date|due on|موعد)\b",
}
_IN = r"\b(?:blocked by|waiting for|depends on|requires|held up by|needs|متوقف علي)\b|بيعطلها"
_OUT = r"\b(?:blocks?|blocking|delays?|holding up|prevents?|يعطل|بيعطل|معطل)\b"
_OPEN = r"\b(?:open|unresolved|unfinished|pending|in progress|مفتوح\w*)\b"
_CLOSED = r"\b(?:closed|resolved|completed|done|مقفول\w*)\b"


def _direction(text, target, pattern):
    # Bind the relation to the requested endpoint, not merely to the sentence.
    keys = list(pattern.finditer(text.upper()))
    for i, item in enumerate(keys):
        if item[0] != target:
            continue
        before = text[keys[i-1].end() if i else 0:item.start()]
        after = text[item.end():keys[i+1].start() if i+1 < len(keys) else None]
        if re.search(_IN, after) or re.search(_OUT, before):
            return "incoming"
        if re.search(_OUT, after) or re.search(_IN, before):
            return "outgoing"


def _explicit_open(text, blocker):
    # A process waiting on something isn't a statement of a ticket's status.
    key = re.escape(blocker.casefold())
    state = r"(?:open|unresolved|unfinished|in progress|مفتوح[ةه]?)"
    return re.search(rf"\b{key}\s+(?:is |remains |still |حالتها )+{state}\b|"
                     rf"\b{key}\s*[(\[]\s*{state}\s*[)\]]|"
                     rf"\b{state}\s+(?:(?:ticket|issue) )?{key}\b", text)


def relevant(question, excerpt, pattern, keys):
    q = normalized(question)
    fields = {f for f, terms in _FIELDS.items() if re.search(terms, q)}
    if not fields or not keys:
        return excerpt
    keep = []
    for sentence in re.split(r"(?<=[.!?؟;؛])\s+", excerpt):
        text = normalized(sentence)
        subjects = set(pattern.findall(sentence.upper()))
        if not keys <= subjects or sentence.endswith(("?", "؟")):
            continue
        if re.search(r"\b(?:maybe|might|proposed|possibly|if|could|ربما|لو)\b", text):
            continue
        if not all(re.search(_FIELDS[f], text) for f in fields):
            continue
        if fields - {"blocker"} and subjects != keys:
            continue
        if "owner" in fields and re.search(
                r"\b(?:unknown|unassigned|tbd|not assigned|not responsible|no owner|not yet|nobody|vacant|"
                r"who|not decided|to be assigned|no longer|مش|لسه|غير محدد)\b", text):
            continue
        if "blocker" in fields:
            if len(subjects) > 2:
                continue
            target = pattern.findall(question.upper())[0]
            expected = _direction(q, target, pattern) if len(keys) == 2 else None
            if len(keys) == 1 and re.search(r"does .+ block\b|blocks which", q):
                expected = "outgoing"
            if _direction(text, target, pattern) != (expected or "incoming"):
                continue
            if re.search(r"\b(?:open|unresolved|unfinished|pending)\b|(?:exclude|skip|ignore) (?:completed|closed|done)", q):
                blockers = subjects - {target} if expected != "outgoing" else {target}
                if len(blockers) != 1 or not _explicit_open(text, next(iter(blockers))):
                    continue
            if re.search(r"\b(?:not|never|no longer)\b", text) and len(keys) == 1:
                continue
        keep.append(sentence)
    return " ".join(keep)
