"""Conservative comparison of scoped evidence, without inventing agreement."""
import re

_OPPOSITES = (
    (r"blocked|paused|suspended|on hold|disabled", r"unblocked|drained|resumed|enabled|cleared"),
    (r"approved|accepted|authorized", r"rejected|declined|denied"),
    (r"open|reopened|unresolved", r"closed|resolved"),
)
_UNCERTAIN = re.compile(r"\b(?:no|not|never|without|if|unless|might|maybe|cannot|could|shouldn't|isn't|wasn't)\b|\?", re.I)
_STOP = set("from that this were with then they before after which there have been into just here said decision client user team meeting ticket issue".split())


def assessment(comments, items, ar):
    """Only compare a unique, short pair. A plan is not evidence of execution."""
    unknown = ("المصدرين مش كفاية لتأكيد الاتفاق أو التعارض." if ar else
               "The evidence does not establish agreement or a contradiction.")
    if len(comments) != 1 or len(items) != 1:
        return unknown
    left, right = (" ".join((v.get("text") or "").casefold().split()) for v in (comments[0], items[0]))
    if not left or not right or max(len(left), len(right)) > 350:
        return unknown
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
