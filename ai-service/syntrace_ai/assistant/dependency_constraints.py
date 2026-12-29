"""Bind exclusions and causal roles before any route can split the question."""
from dataclasses import dataclass
from enum import Enum
import logging
import re

from . import cancel, dependency_walk, relation_language, semantic_plan, structured_read


class State(Enum):
    ANY = "any"
    OPEN = "open"
    DONE = "done"


@dataclass(frozen=True)
class Request:
    target: str
    origin: str | None
    state: State
    depth: int | None = None
    either_direction: bool = False
    indirect: bool = False
    outgoing: bool = False


# Match predicates, not whole utterances. Bind each negator to its local
# status expression before combining clauses (including a trailing correction).
_DONE = re.compile(r"\b(?:closed|done|finished|completed|resolved)\b|مقفول|مغلق|منتهي|خلص|اتقفل|اتحل|انته")
_OPEN = re.compile(r"\b(?:open|unfinished|unresolved|incomplete|outstanding|pending)\b|مفتوح|شغال|معلق")
_EXCLUDE = re.compile(
    r"\b(?:skip|exclude|excluding|except|ignor(?:e|ing)|omit|without|discard|not|leave out|"
    r"don['’]?t (?:count|show|include|list|consider)|do not (?:count|show|include|list|consider))\b|"
    r"سيبك من|سيب |طنش|مش شامل|من غير|باستثناء|ماعدا|بلاش|شيل|تجاهل|استبعد|مش عايز[هة]?|"
    r"(?:ما ?|م)ت(?:حسب|عرض|حط|ذكر|جيب|دخل|قول|ورين)[^ ]*ش|(?<!\w)مش(?!\w)")
_INCLUDE = re.compile(r"\b(?:including|include|also)\b|بما فيها|حتي لو|كمان")
_INCOMING = re.compile(
    r"\b(?:blockers?|blocks?|blocking|blocked by|prerequisites?|dependencies|holding up|delaying|in the way)\b"
    r"|عطل|عطلا|موقف|ماخر|معوق|عائق|واقف[هة]? (?:علي|في)|بلوك|مانع")
_EFFECT = re.compile(
    r"\b(?:jeopard\w*|impact\w*|affect\w*|risk|influence\w*|downstream|upstream|ripple\w*|cascade\w*|"
    r"propagat\w*|knock.on|consequence\w*|suffer|indirectly|jeopardiz\w*|depend[s]? on)\b"
    r"|ياثر|يتاثر|تتاثر|هتاثر|تاثير|ينعكس|ينتقل|يعطل|يعطلها|هتعطل|في خطر|يضر|هيضر")
_LATE = re.compile(r"\b(?:stall\w*|stuck|halt|stop\w*|slip\w*|delay\w*|slip\w*|late|setback|held up|fall\w* behind|fell behind|"
                   r"miss\w* (?:its |the )?deadline)\b|تاخر|اتاخر|وقف|اتعطل|تتاخر")
_SOURCE = re.compile(r"meeting|transcript|github|commit|slack|comment|notes|email|اجتماع|ميتنج|تعليق|محضر|مستند")
_UNSUPPORTED = re.compile(
    r"\b(?:yesterday|since|until|during|before|after|priority|sprint|between dates|assigned to|"
    r"owned by|count|how many|at least|at most|exactly when|why|when|change|delete|create|reopen|"
    r"update|edit|add|close|assign|only if|unless|except for [a-z]+ team)\b|"
    r"امبارح|تاريخ|اولوي|سبرنت|امتي|احذف|عدل|اقفل|كام تذكر|\d")


def _state(text):
    if re.search(r"(?:do not|don['’]?t|never) (?:exclude|skip|ignore|omit)|م(?:ا ?)?تستبعدش", text):
        return None
    # "without a ticket" binds a prerequisite, not a negated status.
    if _PROVIDER.search(text):
        text = re.sub(r"\bwithout @", "@", text)
    selected = set()
    for clause in re.split(r"[.?!؟،,;؛]", text):
        if _EXCLUDE.search(clause) and not (_DONE.search(clause) or _OPEN.search(clause)):
            return None
        for pattern, value in ((_DONE, State.DONE), (_OPEN, State.OPEN)):
            for match in pattern.finditer(clause):
                prefix = clause[:match.start()]
                suffix = clause[match.end():]
                if _INCLUDE.search(prefix) and not _EXCLUDE.search(prefix):
                    selected.add(State.ANY)
                    continue
                negative = bool(_EXCLUDE.search(prefix) or
                                re.match(r"(?: issues| tickets| work| items)? (?:are )?(?:ignored|excluded|omitted|left out)\b", suffix))
                if negative:
                    value_for_clause = State.OPEN if value == State.DONE else State.DONE
                else:
                    value_for_clause = value
                selected.add(value_for_clause)
    if len(selected) > 1 or (_EXCLUDE.search(text) and not selected):
        return None
    return next(iter(selected), State.ANY)


def _roles(text, keys):
    # A result can be mentioned first. A conditional event is the cause,
    # whereas the subject of a passive impact verb is the affected issue.
    first, second = keys
    left, middle, right = text.split("@")
    # Resolve the conditional event independently of the consequence.
    # A subject in the if-clause is the origin even with a novel event verb.
    condition = r"\b(?:if|should|provided that|in case|لو|اذا|في حالة)\s*$"
    if _EFFECT.search(right) and re.search(condition, left):
        return first, second
    if _EFFECT.search(left + middle) and re.search(condition, middle):
        return second, first
    if re.search(r"\b(?:downstream of|depends on|affected by|impacted by|blocked by|because of|at risk from)\b", middle):
        return second, first
    if re.search(r"\b(?:if|when|لو|اذا)\s*$", middle) and _LATE.search(right):
        return second, first
    if re.search(r"\b(?:if|لو|اذا)\s*$", left) and _LATE.search(middle):
        return first, second
    if re.search(r"\b(?:if|لو|اذا)\s*$", middle) and _EFFECT.search(left + middle):
        return second, first
    if re.search(r"affected|impacted|يتاثر|تتاثر", left + middle) and re.search(r"\b(?:by|from|بسبب|من)\b", middle):
        return second, first
    if re.search(r"\b(?:upstream of|on|in|from|of)\s*$", left) and _LATE.search(left):
        return first, second
    if re.search(r"\b(?:affect|impact|influence|jeopardize|put|reach|upstream of|to|delay|block)\b|ياثر|يعطل|يضر|هتاثر", middle):
        return first, second
    if _EFFECT.search(left + middle) and re.search(r"\b(?:on|for|علي)\s*$", middle):
        return first, second
    if _LATE.search(middle) and _EFFECT.search(right):
        return first, second
    return None


def _partial(ar):
    answer = ("مقدرتش أتحقق من كل الشروط في نطاقك. مش هعرض نتائج من غير الفلتر."
              if ar else "I couldn't verify all the requested conditions in your scope. No unfiltered results are shown.")
    return dict(status="ok", source="partial", links=[], answer=answer)


def execute(request, ctx, ar):
    cancel.check()
    if request.origin:
        return dependency_walk.answer(
            (request.target, request.origin, request.depth, False), ctx, ar,
            active_path=request.state == State.OPEN, either_direction=request.either_direction,
            indirect=request.indirect)
    if request.state == State.OPEN and not request.outgoing:
        return structured_read._open_blockers(request.target, ctx, ar) or _partial(ar)
    card = structured_read._filter_card(request.target, ctx)
    if not card:
        return _partial(ar)
    return structured_read._relationships(
        request.target, ctx, [card], ar, outgoing=request.outgoing,
        filtered=request.state != State.ANY, done_only=request.state == State.DONE) or _partial(ar)


def normalize(text):
    text = semantic_plan.normalized(text)
    text = text.translate(str.maketrans("أإآىـ", "اااي "))
    return relation_language.canonical(text.replace("’", "'"))


# A waiting subject consumes a prerequisite. A ticket used as the
# complement of the same predicate provides it. Bind this before routing.
_WAIT = r"(?:wait(?:s|ing)?|depend(?:s|ing)?|rel(?:y|ies|ying)|held up|stuck|مستني\w*|منتظر\w*|متوقف\w*|واقف[هة]?)"
_PROVIDER = re.compile(rf"{_WAIT}\s+(?:(?:on|upon|for|by|علي)\s+)?@|(?:cannot|can['’]t|unable to) (?:proceed|start|continue|move forward) without @")
_CONSUMER = re.compile(rf"@\s+(?:(?:is|still|currently|لسه)\s+)*{_WAIT}")
_OBSTACLE = re.compile(r"\b(?:obstacles?|prevent\w*|imped\w*|hind\w*|stall\w*|stopping|between|"
                      r"clear\w*|progress\w*|proceed\w*|move\w*|advance\w*|gating|barriers?)\b|تعوق|مانع|عقبه")
_EXTRA = re.compile(r"\b(?:milestone|labels?|versions?|epic|team|reporter|authors?|dates?|history|"
                    r"deadline|time|when|schedule|calendar|roadmap|plan|estimate|compare|summary|customer|client|named|worklog|assignee|reported|approval|earlier|today|tomorrow|previous|last|next|only from|"
                    r"including|unless|or|either|both|indirect|chain|hops?|steps?|all levels)\b|"
                    r"النهارده|بكره|امس|الاسبوع|(?<!\w)[وفلب]?(?:قبل|بعد)|الماضي")


def implicit_direction(text):
    """True for downstream, False for upstream, None for unbound."""
    provider = _PROVIDER.search(text)
    consumer = _CONSUMER.search(text)
    if bool(provider) == bool(consumer):
        return None
    return bool(provider)


def is_outgoing(text):
    if implicit_direction(text) is True:
        return True
    return bool(re.search(
            r"\bdoes @ (?:directly )?block\b|@ (?:is )?(?:directly )?block(?:ing|s)\b|blocked by @|@ بيعطل", text))


def answer(question, ctx, key_pattern, ar):
    keys = key_pattern.findall(question.upper())
    if not keys or "@" in question:
        return None
    text = normalize(key_pattern.sub("@", question.upper()))
    chain = relation_language.nested(text)
    if chain is not None and (chain or not dependency_walk.plan(text.rstrip(" ?.؟!"), keys)):
        if not chain or keys[0].rsplit("-", 1)[0] not in ctx.allowed_projects:
            return _partial(ar)
        try:
            return dependency_walk.answer(
                (keys[0], None, chain.depth, chain.inner_open), ctx, ar,
                active_path=chain.every_open) or _partial(ar)
        except Exception:
            logging.getLogger(__name__).warning("Nested dependency read unavailable")
            return _partial(ar)
    if len(keys) == 1 and _INCOMING.search(text) and re.search(
            r"\b(?:not|never) (?:blocking|delaying|holding up)|مش (?:معطل|موقف)|"
            r"\b(?:msh|mesh|mish) blocking", text):
        return _partial(ar)
    excluded = _EXCLUDE.search(text)
    incoming = _INCOMING.search(text)
    effect = _EFFECT.search(text) or (_LATE.search(text) and re.search(r"\b(?:if|لو|اذا)\b", text))
    filtered = excluded or _OPEN.search(text) or _DONE.search(text)
    implicit = False
    if len(keys) == 1 and filtered:
        direction = implicit_direction(text)
        implicit = direction is not None or (not incoming and _OBSTACLE.search(text))
        if implicit and (_SOURCE.search(text) or _UNSUPPORTED.search(text) or _EXTRA.search(text)
                         or len(text) > 240 or keys[0].rsplit("-", 1)[0] not in ctx.allowed_projects):
            return _partial(ar)
        if implicit and (_state(text) not in (State.OPEN, State.DONE)
                         or re.search(r"\b(?:not waiting|never|not blocked|not dependent|not relying|"
                                      r"not held|except for|only if|disregard)\b|مش مستني", text)):
            return _partial(ar)
        if implicit and direction is None:
            # A bounded obstacle reading needs a goal for the named subject.
            # Never infer a release filter from a named version or milestone.
            goal = re.search(r"(?:between @ and (?:release|delivery|completion)\b|"
                             r"(?:for|preventing|stopping|keeping|hindering) @\b|@ (?:from|to)\b)", text)
            predicate = " ".join(part for part in re.split(r"[.?!؟،,;؛]", text)
                                 if "@" in part or not _EXCLUDE.search(part))
            if not goal or not semantic_plan.matches_role(
                    text.replace("@", "the issue"), "obstacle",
                    predicate=predicate.replace("@", "the issue").strip()):
                return _partial(ar)
    constrained = (incoming or implicit) and filtered
    if not constrained and not (len(keys) >= 2 and effect):
        return None
    if _SOURCE.search(text):
        return _partial(ar)
    if len(keys) > 2 or any(k.rsplit("-", 1)[0] not in ctx.allowed_projects for k in keys):
        return _partial(ar)
    # Preserve explicit tier boundaries. A constraint on the first tier
    # does not automatically apply to all its ancestors.
    explicit = dependency_walk.plan(text.rstrip(" ?.؟!"), keys)
    if explicit and (explicit[2] == 2 and explicit[3] or len(keys) == 2 and not constrained):
        try:
            return dependency_walk.answer(explicit, ctx, ar) or _partial(ar)
        except Exception:
            logging.getLogger(__name__).warning("Explicit dependency read unavailable")
            return _partial(ar)
    if len(keys) == 1 and re.search(r"their blockers|blockers of (?:the )?(?:unfinished|open)|blocking them|their dependencies|remaining ones", text):
        return _partial(ar)
    if len(keys) == 2 and not effect:
        return _partial(ar) if excluded else None
    if (_UNSUPPORTED.search(text) or len(text) > 360 or
            re.search(r"\b(?:assigned to|owned by|from team|by user|due|deadline of|blocked since|"
                      r"not only|don't ignore|do not ignore|never|instead of|except for)\b|ماعدا تذكرة", text)):
        return _partial(ar)
    state = _state(text)
    if state is None:
        return _partial(ar)
    if len(keys) == 1:
        outgoing = is_outgoing(text)
        if re.search(r"downstream|outgoing|@ (?:معطل|موقف) مين|indirect|transitive|غير مباشر", text):
            return _partial(ar)
        if outgoing and (state == State.ANY or re.search(r"blockers?|prerequisites?|dependencies", text)):
            return _partial(ar)
        request = Request(keys[0], None, state, outgoing=outgoing)
    else:
        unordered = "between @ and @" in text
        roles = tuple(keys) if unordered else _roles(text, keys)
        if not roles or keys[0] == keys[1] or state == State.DONE:
            return _partial(ar)
        if re.search(r"\b(?:hops?|steps?|via|never)\b", text):
            return _partial(ar)
        direct = re.search(r"\bdirect(?:ly)?\b|بشكل مباشر", text)
        indirect = bool(re.search(r"\bindirect(?:ly)?\b|غير مباشر", text))
        if direct and indirect:
            return _partial(ar)
        request = Request(roles[1], roles[0], state, 1 if direct else None, unordered, indirect)
    try:
        return execute(request, ctx, ar)
    except Exception:
        # Never hand a constrained request to a generic card or free-form agent.
        logging.getLogger(__name__).warning("Constrained dependency read unavailable")
        return _partial(ar)
