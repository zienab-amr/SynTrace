"""Short, directed dependency walks with an explicit filter on the first upstream tier."""
import re

from . import cancel

_NUMBERS = "zero one two three four five".split()
_DEPTH = re.compile(r"\b([1-5]|one|two|three|four|five)[ -](?:(?:blocking|dependency) )?(?:hops?|steps?|links?|edges?|levels?)\b")
_OPEN = r"(?:open|outstanding|unresolved|unfinished|incomplete|still open)"
_NOUN = r"(?:prerequisites|dependencies|blockers|blocking (?:tickets|issues|tasks))"
_OWNERS = r"(?:(?:[.?!,] | and )(?:name|show|give|include|list) (?:the |their |each )?(?:path and |chain and )?(?:owners?|assignees?))?"
_DIRECT = re.compile(
    rf"(?:(?:which|what|list|show|name|identify|give me) (?:the )?{_OPEN} (?:direct )?"
    rf"(?:{_NOUN} (?:for|of|on)|(?:tickets|issues|tasks) (?:are )?blocking) @"
    rf"|(?:which|what) (?:direct )?{_NOUN} (?:for|of) @ (?:remain|are) {_OPEN})"
    rf"(?: and (?:leave (?:the )?(?:finished|completed|closed) (?:work|ones|issues) out|ignore closed ones))?{_OWNERS}")
_SECOND = re.compile(
    rf"(?:(?:who (?:is blocking|blocks|owns the blockers of)|what blocks|list the blockers of) (?:the )?{_OPEN} (?:direct )?{_NOUN} (?:of|for) @"
    rf"|for @,? (?:only consider (?:the )?{_OPEN} (?:direct )?{_NOUN}|(?:exclude|skip|ignore) (?:the )?(?:closed|done|completed) (?:direct )?{_NOUN})[.?!,] "
    rf"(?:who (?:is responsible for|owns) (?:their blockers|the (?:tickets|issues) blocking (?:the remaining ones|them))|what blocks (?:them|the rest)))"
    rf"{_OWNERS}")
# Full clause match avoids treating arbitrary comparisons or exclusions as path requests.
_PATH = re.compile(
    r"(?:(?:can you )?(?:find|show|trace|follow|walk|list|give me) (?:all |the |a )?"
    r"(?:# )?(?:(?:blocking|dependency|blocks) )?(?:path |chain |chain of blockers )?from @ (?:back )?to @"
    r"|starting (?:at|from|with) @,? (?:trace|follow|walk|go|list|show) (?:all |the )?(?:back )?# "
    r"(?:(?:along |via |of )?(?:incoming |upstream )?(?:blockers|blocking links|dependencies) )?(?:back )?to @)"
    r"(?:[.?!,] (?:include|list|name|show|give) (?:all |each |the )?(?:intermediate )?(?:tickets?|keys?|owners?|assignees?|steps?))?")



# Parse independent constraints before clause splitting. Unknown words are
# significant: leave unrepresentable requests to the full planner.
_ROUTE = re.compile(r"\b(?:path|chain|route|sequence|trail)\b")
_REL = re.compile(r"\b(?:blocks|blocking|blockers|dependencies|dependency)\b")
_ENDPOINTS = re.compile(r"\bfrom @ (back )?to @")
_DELAY = re.compile(r"if @ (?:slips|is delayed|falls behind),? (?:through which (?:issues|tickets) )?"
                    r"(?:how )?(?:could|would|can) (?:that delay @|@ be delayed)")
_DISPLAY = re.compile(r"\b(?:please|can you|could you|me|map|trace|show|find|follow|list|walk|give|outline|"
                      r"include|name|identify|draw|the|a|an|full|complete|directed|every|each|all|intermediate|"
                      r"issues?|tickets?|steps?|keys?|edges?|links?|via|using|along|of|and)\b")
_EXCLUDE = re.compile(r"\b(?:ignore|forget|skip|omit|exclude|excluding|disregard|without) (?:the )?"
                      r"(?:closed|completed|done|resolved|finished)(?: (?:ones|items|work|issues|tickets|tasks|dependencies|blockers))?\b")
_INCOMING = re.compile(r"\b(?:blocking|holding up|delaying) @|"
                       r"\b(?:blockers|dependencies|prerequisites) (?:of|for|on) @")
_PROJECTION = re.compile(r"\b(?:and |with )?(?:(?:include|show|list|give|name) )?(?:their |the )?(?:owners|assignees)\b"
                         r"|\b(?:and )?who (?:owns|has) (?:them|it)\b")


def _filtered(text):
    if text.count("@") != 1 or not re.search(r"\b(?:which|what|show|name|list|who)\b", text):
        return False
    rest, exclusions = _EXCLUDE.subn(" ", text)
    rest, positive = re.subn(r"\b(?:unfinished|open|outstanding|unresolved|incomplete)\b", " ", rest)
    if not (exclusions or positive) or exclusions > 1 or positive > 1:
        return False
    rest = _PROJECTION.sub(" ", rest)
    rest, relations = _INCOMING.subn(" ", rest)
    rest = re.sub(r"\b(?:which|what|show|list|name|the|are|is|left|still|direct|right now|"
                  r"issues|tasks|tickets|dependencies|blockers)\b", " ", rest)
    return relations == 1 and not rest.strip(" ,.!?")


def _route(text, keys, matches):
    if text.count("@") != 2 or len(matches) > 1 or len(_ROUTE.findall(text)) != 1:
        return None
    if not re.search(r"\b(?:trace|map|show|find|follow|list|walk|give|outline|draw|could|can|would)\b", text):
        return None
    rest = _DEPTH.sub(" ", text)
    endpoints = _ENDPOINTS.search(rest)
    delay = _DELAY.match(rest)
    if endpoints:
        if not (_REL.search(rest) or matches) or re.search(r"\b(?:via|using|along) (?:the )?(?:intermediate|issues?|tickets?)\b", rest):
            return None
        reverse = bool(endpoints[1])
        rest = _ENDPOINTS.sub(" ", rest)
    elif delay:
        reverse = False
        rest = rest[delay.end():]
    else:
        return None
    if _DISPLAY.sub(" ", _REL.sub(" ", _ROUTE.sub(" ", rest))).strip(" ,.?!"):
        return None
    origin, root = reversed(keys) if reverse else keys
    return root, origin, _depth(matches[0][1]) if matches else None, False


def _depth(token):
    return int(token) if token.isdigit() else _NUMBERS.index(token)


def plan(text, keys):
    if len(text) > 320:
        return None
    if len(keys) == 1:
        if _SECOND.fullmatch(text):
            return (keys[0], None, 2, True)
        if _DIRECT.fullmatch(text) or _filtered(text):
            return (keys[0], None, 1, True)
    if len(keys) != 2 or keys[0] == keys[1] or "#" in text:
        return None
    matches = list(_DEPTH.finditer(text))
    if len(matches) != 1 or not _PATH.fullmatch(_DEPTH.sub("#", text)):
        return _route(text, keys, matches)
    depth = _depth(matches[0][1])
    reverse = bool(re.search(r"\b(back|incoming|upstream)\b", text))
    origin, root = reversed(keys) if reverse else keys
    return root, origin, depth, False


class Incomplete(Exception):
    pass


def answer(spec, ctx, ar, *, either_direction=False, active_path=False, indirect=False):
    from .structured_read import _edges, _read, _result, _open_blockers
    root, origin, depth, filtered = spec
    if filtered and depth == 1:
        return _open_blockers(root, ctx, ar)
    cards, edges = {}, {}

    def card(key):
        if key not in cards:
            cancel.check()
            if len(cards) >= 40:
                raise Incomplete
            record = _read(key, ctx)
            if not record:
                raise Incomplete
            cards[key] = record
        return cards[key]

    def links(key):
        if key not in edges:
            cancel.check()
            if len(edges) >= 40:
                raise Incomplete
            found = _edges(key, ctx)
            if found is None:
                raise Incomplete
            edges[key] = found
        return edges[key]

    try:
        card(root)
        if origin:
            card(origin)
        frontier = [(root,)]
        # Unknown length asks for a shortest verified path, never an
        # assertion of global absence beyond the search bound.
        for level in range(depth or 5):
            following = []
            for path in frontier:
                for key, edge in links(path[0]).items():
                    if edge['outgoing'] or key in path:
                        continue
                    if (level == 0 and filtered) or active_path:
                        category = str(card(key).get('status_category')).casefold()
                        if category == 'done':
                            continue
                        if category not in ('new', 'indeterminate', 'to do', 'in progress'):
                            raise Incomplete
                    if origin and depth and level == depth - 1 and key != origin:
                        continue
                    if len(following) >= 32:
                        raise Incomplete
                    following.append((key,) + path)
            if depth is None:
                reached = [path for path in following if path[0] == origin and (not indirect or level > 0)]
                if reached or level == 4:
                    frontier = reached
                    break
            frontier = following
            if not frontier:
                break
        if not frontier and depth is None:
            if either_direction:
                return answer((origin, root, None, False), ctx, ar, active_path=active_path, indirect=indirect)
            msg = (f"لم أجد مسار تعطيل من {origin} إلى {root} في حدود ٥ خطوات." if ar else
                   f"No recorded blocking path from {origin} to {root} within 5 hops.")
            if indirect:
                msg = (f"لم أجد مسار تعطيل غير مباشر من {origin} إلى {root} في حدود ٥ خطوات." if ar else
                       f"No recorded indirect blocking path from {origin} to {root} within 5 hops.")
            if active_path:
                msg = ("بعد استبعاد التذاكر المنتهية، " if ar else "Excluding completed blockers: ") + msg
            return _result([msg], [cards[origin], cards[root]])
        if not frontier:
            en = f"No recorded {depth}-hop blocking path from {origin} to {root}." if origin else (
                f"No recorded blockers of the unfinished direct blockers of {root}.")
            msg = (f"مفيش مسار تعطيل مسجل من {origin} إلى {root} بطول {depth} خطوات." if origin else
                   f"مفيش معطلات مسجلة للمعطلات المباشرة المفتوحة لـ {root}.") if ar else en
            if not origin and not filtered:
                msg = (f"لم أجد سلسلة تعطيل مسجلة تنتهي عند {root} بطول {depth} خطوات." if ar
                       else f"No recorded {depth}-hop blocking chain ending at {root}.")
            if active_path:
                msg = ("بعد استبعاد التذاكر المنتهية، " if ar else "Excluding completed blockers: ") + msg
            return _result([msg], [cards[k] for k in (root, origin) if k])
        lines, used = [], {}
        for path in sorted(frontier):
            for a, b in zip(path, path[1:]):
                if not links(a).get(b, {}).get('outgoing'):
                    raise Incomplete
                used[a], used[b] = card(a), card(b)
                line = f"{a} يعطل {b}." if ar else f"{a} blocks {b}."
                if line not in lines:
                    lines.append(line)
        label = "المسؤول" if ar else "Assignee"
        lines.extend(f'{k} · {label}: {c["assignee"]}' for k,c in used.items() if k != root)
        return _result(lines, used.values())
    except Incomplete:
        msg = "مش قادر أتحقق من المسار كامل في نطاقك." if ar else "I can't verify the full dependency path in your scope."
        return dict(status="ok", source="partial", answer=msg, links=[])
