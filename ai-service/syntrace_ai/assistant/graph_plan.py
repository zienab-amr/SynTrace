"""Constrained read plans. Similarity proposes a family, never a key or a fact."""
import re
from dataclasses import dataclass
from datetime import date
from enum import Enum
from functools import lru_cache

from . import intent, people_read, structured_read
from syntrace_ai.graph import query_engine as graph


class Op(str, Enum):
    COMMENT = "latest_comment"
    ACCOUNT = "compare_accounts"
    HISTORY = "assignment_at"
    CHAIN = "upstream_two"
    OPEN = "open_blockers"
    EDGE = "direction"


@dataclass(frozen=True)
class Point:
    date: str
    before: bool = False


@dataclass(frozen=True)
class Plan:
    op: Op
    keys: tuple[str, ...]
    points: tuple[Point, ...] = ()


_EXAMPLES = {
    "people": ("What does the latest comment on SYNT-1 say?",
               "Read out the most recent comment for SYNT-1",
               "Who left the newest note on SYNT-1 and what was written?",
               "هل صاحب آخر تعليق على SYNT-1 هو المسؤول الحالي؟",
               "Does the user assigned to SYNT-1 match the latest commenter?",
               "meen sa7eb a5er comment 3ala SYNT-1"),
    "time": ("Whose responsibility was SYNT-1 as of March 7, 2024?",
             "مين كان ماسك SYNT-1 يوم 2025-01-01؟",
             "Who owned SYNT-1 before and after the reassignment?"),
    "links": ("Which unresolved dependencies prevent delivery of SYNT-1?",
              "Find upstream blockers and their assignees for SYNT-1",
              "Does SYNT-1 block SYNT-1 or the other way around?",
              "ايه التذاكر اللي لسه معطلة SYNT-1؟"),
    "other": ("Update SYNT-1 and add a comment", "Explain the resolution of SYNT-1",
              "What does the meeting say about SYNT-1?"),
}


@lru_cache(maxsize=1)
def warmup():
    from syntrace_ai.graph.embeddings import embed_texts
    pairs = [(family, text) for family, examples in _EXAMPLES.items() for text in examples]
    vectors = embed_texts([text for _, text in pairs])
    if len(vectors) != len(pairs):
        raise ValueError("incomplete intent embeddings")
    return [(family, intent._normalize(v)) for (family, _), v in zip(pairs, vectors)]


def matches(question, families):
    from syntrace_ai.graph.semantic_search import _query_vector
    try:
        v = intent._normalize(_query_vector(intent._shape(question)))
        scores = [(sum(x*y for x, y in zip(v, w)), family)
                  for family, w in warmup() if len(v) == len(w)]
        best = max(s for s, family in scores if family in families)
        return best >= .54 and best > max(s for s, family in scores if family not in families) + .015
    except Exception:
        return False  # retain normal planning when embeddings are unavailable


_MONTHS = ("january february march april may june july august september october november december").split()
_DATE = re.compile(r"\b(?:\d{4}-\d\d-\d\d(?:t\d\d:\d\d(?::\d\d)?(?:z|[+-]\d\d:\d\d))?|"
                   r"(" + "|".join(_MONTHS) + r") (\d{1,2}),? (\d{4}))\b")


def build(question, pattern):
    keys = tuple(pattern.findall(question.upper()))
    if len(keys) not in (1, 2) or len(set(keys)) != len(keys) or len(question) > 260:
        return None
    text = " ".join(pattern.sub(" ", question.upper()).casefold().split())
    # Reject modifiers and extra intents that cannot be represented by a plan.
    if re.search(r"\b(not|never|except|without|unless|if|why|previous|first|earliest|second|"
                 r"meeting|transcript|github|commit|slack|status|priority|sprint|project|"
                 r"due|yesterday|today|tomorrow|between|since|after|during|until|ago|"
                 r"add|post|assign|change|update|delete|write|مش|غير|أول|اول|(?:ال)?اجتماع|قبلها)\b", text):
        return None
    points = []
    for m in _DATE.finditer(text):
        raw = m[0].upper()
        if m[1]:
            try:
                raw = date(int(m[3]), _MONTHS.index(m[1])+1, int(m[2])).isoformat()
            except ValueError:
                return None
        prefix = text[:m.start()].strip()
        if len(raw) == 10 and re.search(r"started|midnight|start of|بداية", text):
            raw += "T00:00:00Z"
        points.append(Point(raw, bool(re.search(r"\b(before|قبل)$", prefix))))
    rest = _DATE.sub(" ", text)
    # A topic match is insufficient for filtered reads, writes or multi-source requests.
    if re.search(r"\b(by|from|excluding|besides|instead|only if|earlier|penultimate|next|"
                 r"last week|last month|last year|edit|create|remove|set|send|close|reopen|"
                 r"resolution|description|summary|worklog|email|branch|pull request|release|"
                 r"how many|count|total|list all|all comments|comments|history|changes|"
                 r"بدون|بس لو|ليه|غيره|امس|امبارح|أمس|بكره|بكرة|مش|msh|mesh)\b", rest):
        return None
    comment = re.search(r"\b(comment|commenter|note|تعليق|كومنت|ta3lee2)\b", rest)
    owner = re.search(r"\b(assignee|assignment|assigned|owner|owned|responsible|handled|had|"
                      r"ماسك|المسؤول|مسؤول|masek)\b", rest)
    if re.search(r"\b(wasn|isn|don|didn|doesn|no|nor|minus|exclude|excluding|except|"
                 r"closed only|only closed|last two|oldest|prior|also show|also tell|plus|"
                 r"assigned by|end of|morning|evening|noon|afternoon|night|local time|"
                 r"est|pst|cet|gmt|cairo|utc[+-]|before midnight|ago|من غير|ماعدا)\b", rest):
        return None
    if comment or points:
        if re.search(r"block|dependenc|معطل|deadline|created|closed|completed|resolved|review|"
                     r"hours|minutes|days|week|months|years|before that|when it|assigned to \w", rest):
            return None
        if len(keys) != 1 or len(points) > 2 or re.search(r"\b\d+\b|:\d|[+-]\d", rest):
            return None
        if comment:
            if not re.search(r"\b(latest|last|newest|most recent|آخر|اخر|a5er|akher)\b", text):
                return None
            if points and not (owner and re.search(r"\b(now|current|دلوقتي)\b", text)):
                return None
            if owner and re.search(r"what did|what was|say|text|قال", rest):
                return None
            if owner and not re.search(r"\b(same|different|compare|account|accounts|was|is|did|one|هو|نفس)\b", rest):
                return None
            op = Op.ACCOUNT if owner else Op.COMMENT
            families = {"people", "time"} if points else {"people"}
        elif owner and re.search(r"\b(who|whose|compare|assignee|owner|مين|من|meen|min)\b", rest):
            if len(points) == 1 and points[0].before and re.search(r"\b(at (that|the) (exact )?(time|moment|instant)|وقتها)\b", rest):
                points.append(Point(points[0].date))
            op, families = Op.HISTORY, {"time", "people"}
        else:
            return None
    elif re.search(r"block|holding up|dependencies|معطل", rest):
        # Never reduce a nested dependency or constrained path to one edge.
        if re.search(r"\b(hops?|steps?|links?|edges?|levels?|path|dependencies of|their blockers)\b", rest) and not re.search(r"\b(two|2)[ -]hops?\b", rest):
            return None
        families = {"links"}
        if re.search(r"\b(outgoing|downstream|blocking others|blocks which|blocked by whom|"
                     r"directly blocks|and which|or more|at least|how long|dates|times)\b", rest):
            return None
        if len(keys) == 2 and not re.search(r"open|closed|done|only|indirect|chain|upstream|downstream|both owners|owners|dependenc", rest):
            op = Op.EDGE
        elif len(keys) == 1 and re.search(r"incoming|upstream|back", rest) and re.search(
                r"\b(two|2)[ -]hops?\b", rest) and not re.search(r"skip|only|exclude|unfinished", rest):
            op = Op.CHAIN
        elif len(keys) == 1 and re.search(r"unfinished|still blocking|skip completed|open blockers|لسه معطل", rest) and not re.search(r"chain|hop|downstream|indirect", rest):
            op = Op.OPEN
        else:
            return None
    else:
        return None
    return Plan(op, keys, tuple(points)) if matches(question, families) else None


def execute(plan, ctx, ar=False):
    if not plan or len(plan.keys) != (2 if plan.op == Op.EDGE else 1):
        return None
    if any(k.rsplit("-", 1)[0] not in ctx.allowed_projects for k in plan.keys):
        return None
    key = plan.keys[0]
    if plan.op == Op.CHAIN:
        result = structured_read._chain(key, ctx)
    elif plan.op == Op.OPEN:
        result = structured_read._open_blockers(key, ctx, ar)
    elif plan.op == Op.EDGE:
        result = structured_read._direction(plan.keys, ctx, False, include_owner=True)
    else:
        card = graph.people_snapshot(key, ctx)
        if not card or card["key"] != key or not card.get("url"):
            return None
        lines = []
        if plan.points:
            rows = graph.get_assignment_history(key, ctx, limit=people_read._LIMIT + 1)
            for point in plan.points:
                at = dict(date=point.date, when="before" if point.before else "at")
                lines.append(people_read._history(card, ctx, at, None, None, ar, rows=rows))
        if plan.op in (Op.COMMENT, Op.ACCOUNT):
            if plan.points:
                lines.append("السجل فيه أسماء فقط ولا يثبت هوية الحساب وقتها." if ar else
                             "Historical names alone cannot verify account identity then.")
            detail = people_read.latest_lines(card, plan.op == Op.ACCOUNT, ar)
            if not detail:
                return None
            lines.extend(detail)
        if not lines:
            return None
        result = dict(status="ok", source="graph_query", answer="\n".join(lines),
                      links=[dict(key=key, url=card["url"])])
    if not result:
        return None
    cited = {link["key"] for link in result["links"] if link.get("url")}
    if not set(plan.keys) <= cited or any(k.rsplit("-", 1)[0] not in ctx.allowed_projects for k in cited):
        return None
    return result


def consistent(text, evidence, question=""):
    """Do not let generated conclusions override or invent account comparisons."""
    claim = re.compile(r"\b(?:same|different|distinct|separate) (?:jira )?(?:account|user|person)s?\b"
                       r"|نفس (?:حساب|الشخص)|حسابين مختلفين", re.I)
    if not evidence:
        return not (claim.search(text) and re.search(r"comment|author|تعليق|كومنت", question, re.I))
    expected = [line for record in evidence for line in record.splitlines()]
    return text.strip().splitlines() == expected
