"""Lexical normalization for scoped relation reads, never for keys or answer data."""
from dataclasses import dataclass
import re


# Digits inside Arabizi words are consonants. Keep standalone numbers and
# unknown words intact so cost, date and other unsupported filters stay visible.
_WORDS = (
    (r"(?:b[iye]?)?m[eia]*[3a]a?t+[aei]*l(?:a|ah|een|in)?|(?:by)?[yie]?[3a]at+[aei]*l", "blocking"),
    (r"(?:meetings?|meetingat|egt[iema]+3|e?gtema3|mo7dar)", "meeting"),
    (r"embare7|embareh|yesterday", "yesterday"),
    (r"m[ei]wa[2k]+[ae]f[a]?|ma2a5ar|mawa2af", "blocking"),
    (r"m[ei]?st[aie]n+[iy][aheo]*|mestan(?:ya|i|y)", "waiting"),
    (r"ma?t(?:7seb|7sib|geb|geeb|3red|7ot)sh|bala+sh|estab3ed|tana+sh", "exclude"),
    (r"ma[2kq]fo+l(?:a|ah|een|in)?|5[ae]l[ae]s|khalas|et2afel|et2afal", "closed"),
    (r"maft[o0]+7(?:a|ah|een|in)?|shaghal[a]?", "open"),
    (r"m(?:ee+|ii+|ei|ie|i)n", "who"),
    (r"[ea]h|eih", "what"),
    (r"[ea]l+l?[iy]+", "that"),
    (r"[ea]l", "the"),
    (r"b[ie]?t[oau]+3|b[ie]?ta3", "of"),
    (r"l[ei]ss?a", "still"),
    (r"tab|tay[ie]b", "then"),
    (r"aw+[ae]l", "first"),
    (r"wa?7da", "one"),
    (r"m[ae]s+[ei]k(?:ha|o)?|mas[2o]+u?l", "owner"),
    (r"3an(?:ha|o)|b[ie]?ta3ha", "it"),
)
_LEXICON = tuple((re.compile(pattern), value) for pattern, value in _WORDS)


def _word(match):
    word = match.group()
    for pattern, value in _LEXICON:
        if pattern.fullmatch(word):
            return value
    return word


def canonical(text):
    # Called only after keys have been masked, or on a keyless follow-up.
    text = re.sub(r"(?<!\w)الـ?\s*(?=[a-z])", "", text)
    text = re.sub(r"(?<!\w)(?:el|al)[- ]?(?=blockers?\b|tasks?\b|owner\b|assignee\b)", "", text)
    text = re.sub(r"\b[a-z0-9]+\b", _word, text)
    return " ".join(text.split())


@dataclass(frozen=True)
class Chain:
    depth: int
    inner_open: bool
    every_open: bool


# A nested expression is a sequence of relation operators with exactly one
# terminal entity. Bind status qualifiers to a tier or to the whole walk.
_OPERATOR = re.compile(r"\b(?:blockers?|blocks|blocking|holding up|delaying|obstructing|preventing|prerequisites?)\b|(?:ال)?(?:ب?تعطل|بيعطل|معطل|موقف|معوق|معوقات|معطلات)[هة]?")
_BINDER = re.compile(r"\b(?:the|that|of|for|which|what|who|is|are|list|show|find|give|me|"
                     r"tasks?|issues?|tickets?|work|direct|currently|still|directly|please)\b|"
                     r"(?<!\w)(?:ايه|مين|هات|وريني|عايز|عايزة|اللي|الي|ال|بتوع|بتاع|بتاعت|"
                     r"التذاكر|تذاكر|الشغل|المهام|لسه)(?!\w)")
_EVERY = re.compile(r"\b(?:(?:at|on|in) (?:each|every|all) (?:hop|step|tier|level|stage)s?|"
                    r"throughout|all the way|across (?:the )?(?:entire|whole) (?:chain|path))\b|"
                    r"(?:في|علي) (?:كل|جميع) (?:ال)?(?:خطو[هة]|مراحل|مرحله|مستوي|المستويات|خطوات)")
_NOISE = re.compile(r"\b(?:only|issues?|work|tasks?|items?|tickets?|ones?|the|please)\b|"
                    r"(?<!\w)(?:بس|فقط|اللي|الي|التذاكر|ال|اتقفلوا)(?!\w)")


def _empty(text):
    return not text.strip(" ,.?؟،!؛;:-")


def nested(text):
    """Return None outside this grammar, False for unsafe nested reads."""
    from . import dependency_constraints as dc
    if text.count("@") != 1:
        return None
    left, tail = text.split("@")
    ops = list(_OPERATOR.finditer(left))
    if len(ops) < 2:
        return None
    # Do not convert comparisons or parallel predicates into serial hops.
    if len(ops) > 5 or len(text) > 320 or dc._SOURCE.search(text) or dc._UNSUPPORTED.search(text):
        return False
    inner_open = False
    start = 0
    for i, op in enumerate(ops):
        part = _BINDER.sub(" ", left[start:op.start()])
        if dc._OPEN.search(part) and i == len(ops) - 1:
            inner_open = True
            part = dc._OPEN.sub(" ", part)
        if not _empty(part):
            return False
        start = op.end()
    if not _empty(_BINDER.sub(" ", left[start:])):
        return False
    # "Both" quantifies exactly two levels, never an arbitrary chain.
    if len(ops) == 2:
        tail = re.sub(r"\b(?:on|at|in|across) both (hops|steps|levels|tiers|stages)\b", r"at all \1", tail)
    every = bool(_EVERY.search(tail))
    if not _empty(tail):
        if not every or dc._state(tail) != dc.State.OPEN:
            return False
        rest = _EVERY.sub(" ", tail)
        for pattern in (dc._EXCLUDE, dc._DONE, dc._OPEN, _NOISE):
            rest = pattern.sub(" ", rest)
        if not _empty(rest):
            return False
    return Chain(len(ops), inner_open, every)


def owner_slot(text):
    """Return an explicit reference to the upstream end or a singular result."""
    text = canonical(text).strip(" ?.؟!")
    text = re.sub(r"^(?:طب|طيب|then|and|so) ", "", text)
    end = re.search(r"\b(?:first|upstream|earliest in the chain)\b|اول", text)
    owner = re.search(r"\b(?:owner|assignee|owns?|responsible)\b|ماسك|مس[ؤئ]ول", text)
    if not owner:
        return None
    rest = re.sub(r"\b(?:who|is|the|its|that|of|for|in|owner|assignee|owns?|responsible|"
                  r"first|one|end|upstream|chain|ticket|issue|task|it|this)\b|"
                  r"(?<!\w)(?:مين|من|ماسكها|ماسك|المسؤول|المسئول|عن|عنها|بتاعها|بتاع|اول|"
                  r"واحده|واحدة|تذكره|تذكرة|في|السلسلة|السلسله|ال)(?!\w)", " ", text)
    if _empty(rest):
        return "upstream" if end else "selected"


def endpoints(lines, root, depth, projects, key_pattern):
    """Recover upstream referents only from a complete directed walk rendering."""
    incoming = {}
    labelled = set()
    for line in lines:
        edge = re.fullmatch(r"(\S+) (?:blocks|يعطل) (\S+)\.", line)
        if edge and not labelled:
            left, right = edge.groups()
            if any(not key_pattern.fullmatch(k) or k.rsplit("-", 1)[0] not in projects
                   for k in (left, right)):
                return ()
            incoming.setdefault(right, set()).add(left)
            continue
        label = re.fullmatch(r"(\S+) · (?:Assignee|المسؤول): .+", line)
        if not label:
            return ()
        labelled.add(label[1])
    if not incoming or len(incoming) > 40 or labelled != set().union(*incoming.values()):
        return ()
    paths = [(root,)]
    for _ in range(depth):
        paths = [path + (key,) for path in paths
                 for key in incoming.get(path[-1], ()) if key not in path]
        if not paths or len(paths) > 32:
            return ()
    if set().union(*paths) != labelled | {root}:
        return ()
    return tuple(sorted({path[-1] for path in paths}))
