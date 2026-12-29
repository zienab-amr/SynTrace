"""Conservative grammar for present-tense, scoped Jira reads."""
import re

from syntrace_ai.graph import query_engine as graph

# Only complete matches may bypass planning. No token stripping for negation,
# extra clauses, historical conditions, or source restrictions.
_OWNER = (r"(?:who (?:owns|is assigned to|is responsible for)|"
          r"(?:مين|من) (?:المسؤول عن|المسئول عن|ماسك)|"
          r"(?:meen|min) (?:masek|massek|el mas2ool 3an|el mas2ol 3an))")
_STATUS = r"(?:(?:what is |what's )?(?:the |its )?(?:current )?status|حالتها(?: إيه| ايه)?|(?:eh |eih )?(?:el )?status)"
_NOUN = r"(?:assignee|owner|المسؤول|المسئول)"
_AND = r" (?:and |و ?|w )"
_PAIR = rf"(?:status and (?:the )?{_NOUN}|{_NOUN} and (?:the )?status)"
_COMPARE = rf"(?:compare (?:the )?{_PAIR} (?:for|of) @|قارن حالة @ ومين (?:المسؤول|المسئول) عن كل واحدة)"
_IN = r"(?:what blocks @|which (?:tasks|tickets) block @|what is blocking @|what is @ blocked by|who owns (?:the )?(?:tasks|tickets) blocking @|مين (?:المسؤول عن التذاكر اللي بتعطل|معطل) @)"
_OUT = r"(?:what does @ block|which (?:tasks|tickets) does @ block|@ (?:معطلة|معطل) (?:مين|إيه|ايه))"


def shape(question, pattern):
    return pattern.sub('@', ' '.join(question.upper().split())).rstrip(' ?.؟!').lower()


def fields(text):
    """Return (status, owner) or None for the existing router."""
    s = ' '.join(text.split())
    if re.fullmatch(rf'{_OWNER} TICKET{_AND}{_STATUS}', s, re.I) or re.fullmatch(
        rf'(?:ما |ايه |إيه )?حالة TICKET{_AND}(?:مين|من) (?:المسؤول|المسئول) عنها', s, re.I
    ) or re.fullmatch(rf"(?:what (?:are|is) )?(?:the )?{_PAIR} (?:of|for) TICKET", s, re.I):
        return True, True
    if re.fullmatch(rf'{_OWNER} TICKET', s, re.I):
        return False, True
    if re.fullmatch(r'(?:ما حالة TICKET|TICKET (?:status|7aletha eh))', s, re.I):
        return True, False
    return None


def current_fields(key, ctx):
    card = graph.get_workitem_card(key, ctx)
    if card and card.get("incomplete") and not card.get("restricted"):
        return graph.get_workitem_card(key, ctx, fields_only=True)
    return card


def _read(key, ctx):
    card = graph.get_workitem_card(key, ctx)
    if (card and card.get('key') == key and card.get('status') and card.get('url')
            and not card.get('restricted') and not card.get('incomplete')
            and card.get('assignee') and card.get('project') in ctx.allowed_projects):
        return card



# Parse only complete read requests. Unrecognized constraints stay with the agent.
_RECENT = r"(?:latest|last|most recent) comment"
_AUTHOR = r"(?:[.?!] |,? and )(?:include|show|give|name|list) (?:the |its )?(?:comment )?author(?: too)?"
_OWNER_COMMENT = re.compile(
    rf"(?:{_OWNER} @ and (?:what (?:is|was) |show |give me )?(?:its |the )?{_RECENT}"
    rf"|(?:show|give|list) (?:the )?{_RECENT} (?:on|for|of) @ (?:with |and )(?:its |the )?"
    rf"(?:author and (?:the )?)?(?:current )?(?:ticket )?{_NOUN})(?:{_AUTHOR})?(?: in one sentence)?")
_OPEN_ONLY = r"(?:[.?!] |,? )(?:ignore|exclude|skip|omit) (?:the )?(?:closed|resolved|done) (?:issues|tasks|tickets)"
_OWNER_DETAIL = r"(?:[.?!] |,? and )(?:list|show|name|give|include) (?:their |the )?(?:owners|assignees)"
_CHAIN = re.compile(
    r"(?:which (?:tickets?|tasks?|issues?)|what) blocks? (?:a |the )?blockers? of @"
    r"(?:[.?!] (?:show|give|list|include) (?:the )?(?:full )?(?:dependency )?(?:chain|path)"
    r"(?: and (?:the )?(?:owner|assignee) of (?:the )?(?:upstream|first) (?:ticket|issue|task))?)?"
    rf"(?:{_OWNER_DETAIL})?")
_DIRECTION = re.compile(rf"does @ block @(?:,? or (?:vice versa|is it the other way around))?(?P<open>{_OPEN_ONLY})?")
_AR_OPEN = re.compile(
    r"(?:مين|ايه|إيه) (?:اللي )?(?:معطل|بيعطل|بتعطل) @(?: بشكل مباشر)? (?:ولسه مخلصش|ولسه مفتوح|ومخلصش)"
    r"(?:[؟?] (?:عايز[هة]?|هات|اذكر|اعرض) (?:اسم )?(?:المسؤول|المسئول)(?: ورقم التذكرة)?)?")


def _result(lines, cards):
    return dict(status="ok", source="graph_query", answer="\n".join(lines),
                links=[dict(key=c["key"], url=c["url"]) for c in cards])


def _owner_comment(key, ctx):
    card = _read(key, ctx)
    if not card:
        return None
    found = graph.get_recent_comments(key, ctx, limit=2)
    items = found["latest"]
    if not found["total"]:
        detail = "no comments recorded"
    elif not items or not items[0].get("text") or not items[0].get("created"):
        return None
    elif len(items) > 1 and items[0]["created"] == items[1]["created"]:
        return None  # ambiguous latest
    else:
        comment = items[0]
        body = " ".join(comment["text"].split())
        if not body or len(body) > 1500:
            return None
        author = comment.get("author") or "author unknown"
        detail = f'latest comment by {author} ({comment["created"]}): “{body}”'
    return _result([f'{key} · Assignee: {card["assignee"]} · {detail}'], [card])


def _edges(key, ctx):
    rows = graph.get_all_relations(key, ctx)
    if rows is None or len(rows) >= graph.MAX_RESULTS:
        return None
    edges = {}
    for r in rows:
        if r.get("relation") != "BLOCKS":
            continue
        k = r.get("key")
        if (not k or k == key or k.rsplit("-", 1)[0] not in ctx.allowed_projects
                or r.get("restricted") or r.get("incomplete") or not r.get("url")
                or type(r.get("outgoing")) is not bool or k in edges):
            return None
        edges[k] = r
    return edges


_PATH = re.compile(
    r"(?:trace|show|find|give) (?:me )?(?:the |a )?(?:dependency )?path from @ to @"
    r"(?: via blocks| using blocks)"
    r"(?: and (?:name|show|list|identify) (?:the )?(?:person responsible for|assignee of|owner of)"
    r" (?:the )?intermediate (?:ticket|issue|task))?")


def _blocker_owner(root, ctx):
    card = _read(root, ctx)
    if not card:
        return None
    rows = graph.get_all_relations(root, ctx)
    if len(rows) >= graph.MAX_RESULTS:
        return None
    incoming = [r for r in rows if r.get("relation") == "BLOCKS" and r.get("outgoing") is False]
    if len(incoming) != 1:
        return None
    if incoming[0].get("restricted"):
        return _result([f"The blocker of {root} is restricted. I can't verify its assignee."], [card])
    edge = incoming[0]
    other = edge.get("key")
    if not other or other == root or edge.get("incomplete"):
        return None
    blocker = _read(other, ctx)
    if not blocker:
        return None
    return _result([f'{other} blocks {root}. Assignee: {blocker["assignee"]}.'], [card, blocker])


def _chain(root, ctx, origin=None):
    from syntrace_ai.assistant import cancel
    edges = _edges(root, ctx)
    if not edges or origin == root or origin in edges:
        return None
    middle = [k for k, r in edges.items() if not r["outgoing"]]
    if len(middle) > 5:
        return None
    paths = []
    for via in middle:
        cancel.check()
        more = _edges(via, ctx)
        if not more or not more.get(root, {}).get("outgoing"):
            return None
        for start, edge in more.items():
            if not edge["outgoing"] and (origin is None or origin == start):
                paths.append((start, via, root))
    if not paths or len(paths) > 8:
        return None
    keys = dict.fromkeys(k for path in paths for k in path)
    cards = {}
    for k in keys:
        cancel.check()
        cards[k] = _read(k, ctx)
        if not cards[k]:
            return None
    lines = [f"{u} blocks {v}. {v} blocks {w}." for u, v, w in paths]
    lines.extend(f'{k} · Assignee: {card["assignee"]}' for k, card in cards.items() if k != root)
    return _result(lines, cards.values())


def _direction(keys, ctx, open_only, include_owner=False):
    a, b = keys
    if a == b:
        return None
    cards = [_read(k, ctx) for k in keys]
    if not all(cards) or (open_only and any(str(c.get("status_category")).casefold()
            not in ("new", "indeterminate", "to do", "in progress") for c in cards)):
        return None
    edges = _edges(a, ctx)
    if not edges or b not in edges:
        return None
    src, dst = (a, b) if edges[b]["outgoing"] else (b, a)
    lines = [f"{src} blocks {dst}."]
    if include_owner:
        blocker = next(c for c in cards if c["key"] == src)
        lines.append(f'{src} · Assignee: {blocker["assignee"]}')
    return _result(lines, cards)


_BLOCKERS = re.compile(
    r"(?:(?:list|show|give me|what are|which are) (?:the )?(?:direct )?"
    r"(?:(?:issues|tickets|tasks) (?:that (?:are )?)?blocking|blockers (?:of|for))"
    r"|(?:which|what) (?:issues|tickets|tasks) (?:are (?:directly )?blocking|(?:directly )?block)"
    r"|what (?:blocks|is blocking)) @"
    r"(?:[.?!,] | and | )"
    r"(?:ignore|ignoring|skip|excluding|exclude|omit|leaving out|leave out|except) (?:the |any )?"
    r"(?:closed|completed|resolved|done|finished)(?: (?:ones|issues|tickets|tasks|items))?"
    r"(?:(?:[.?!,] | and |, and )(?:list|show|include|name|give)(?: me)? "
    r"(?:the |their |each |its )?(?:owners?|assignees?))?")
_TWO_UPSTREAM = re.compile(
    r"(?:trace|follow|show|list|walk) (?:the |all )?(?:incoming |upstream )?"
    r"(?:dependencies|blockers|blocking branches) (?:of|for|from) @ "
    r"(?:(?:for|back|upstream) )?(?:two|2)[ -](?:steps|hops|levels)"
    r"(?:[?.!, ]+(?:include|show|name|list|give|who owns) (?:the |their )?"
    r"(?:owners|assignees|(?:upstream )?(?:issues|tickets|tasks)))?")
_VIA = re.compile(r"(?:show|explain|trace) (?:how )?@ (?:connects to|is connected to|leads to) @ "
                  r"(?:via|through|using) (?:blockers|blocking links|blocks)")


def _filter_card(key, ctx):
    card = _read(key, ctx)
    if card:
        return card
    sparse = graph.get_workitem_card(key, ctx, fields_only=True)
    if sparse and sparse.get("fields_only") and sparse.get("key") == key:
        return sparse


def _open_blockers(root, ctx, arabic):
    card = _filter_card(root, ctx)
    if not card:
        return None
    result = _relationships(root, ctx, [card], arabic, outgoing=False, filtered=True)
    if result:
        return result
    # Never fall back to an unfiltered card when the edge set is unsafe.
    label = (f"مش قادر أتحقق من كل التذاكر المفتوحة اللي بتعطل {root}." if arabic else
             f"I can't verify the complete set of unfinished blockers for {root}.")
    return dict(_result([label], [card]), source="partial")


def structured(question, ctx, pattern, arabic):
    keys = pattern.findall(question.upper())
    if not keys or len(keys) > 6:
        return None
    if any(k.rsplit('-', 1)[0] not in ctx.allowed_projects for k in keys):
        return None
    text = shape(question, pattern)
    if '@' in question:
        return None
    from . import dependency_walk, people_read, ticket_context
    walk = dependency_walk.plan(text, keys)
    if walk:
        return dependency_walk.answer(walk, ctx, arabic)
    if len(keys) == 1:
        from . import field_projection
        projected = field_projection.answer(text, keys[0], ctx, arabic)
        if projected:
            return projected
        dependent = ticket_context.answer(text, keys[0], ctx, arabic)
        if dependent:
            return dependent
    people = people_read.answer(text, keys, ctx, arabic)
    if people:
        return people
    if len(keys) == 1:
        if re.fullmatch(r"who (?:owns|is assigned to) (?:the )?blocker of @", text):
            return _blocker_owner(keys[0], ctx)
        if _OWNER_COMMENT.fullmatch(text):
            return _owner_comment(keys[0], ctx)
        if _BLOCKERS.fullmatch(text):
            return _open_blockers(keys[0], ctx, arabic)
        if re.fullmatch(r"who (?:blocks|is blocking) @ and what is (?:their|its) (?:ticket )?status", text):
            card = _read(keys[0], ctx)
            if card:
                return _relationships(keys[0], ctx, [card], arabic, outgoing=False, filtered=False)
        if _CHAIN.fullmatch(text) or _TWO_UPSTREAM.fullmatch(text):
            return _chain(keys[0], ctx)
        if (_AR_OPEN.fullmatch(text) or re.fullmatch(rf"{_IN}{_OPEN_ONLY}(?:{_OWNER_DETAIL})?", text, re.I)):
            return _open_blockers(keys[0], ctx, arabic)
    if len(keys) == 2:
        if _PATH.fullmatch(text) or _VIA.fullmatch(text):
            return _chain(keys[1], ctx, origin=keys[0])
        direction = _DIRECTION.fullmatch(text)
        if direction:
            return _direction(keys, ctx, direction["open"])
    normalized = re.sub(r'@(?:\s*(?:,|،|and |و ?)\s*(?:and )?@)+', '@', text)
    # Only a single root is supported. Filter using the Jira status category.
    filtered = re.fullmatch(
        r'(?:compare @[.?!] )?(?:which|what) (?:blockers of|tickets blocking) @ are '
        r'(?:still )?(?:unfinished|unresolved|not done)'
        r'(?:[.?] (?:name|list|show) their (?:owners|assignees))?'
        r'(?: and (?:cite|link) (?:each (?:key|ticket)|them))?', normalized)
    comparison = len(keys) > 1 and re.fullmatch(_COMPARE, normalized, re.I)
    outgoing = bool(re.fullmatch(_OUT, text, re.I))
    incoming = bool(re.fullmatch(_IN, text, re.I))
    root = keys[0]
    if filtered:
        if normalized.startswith('compare '):
            if (len(keys) < 3 or len(set(keys[:-1])) != len(keys) - 1
                    or keys[-1] not in keys[:-1] or text[text.index('block'):].count('@') != 1):
                return None
        elif len(keys) != 1:
            return None
        root = keys[-1]
        keys = list(dict.fromkeys(keys))
    elif len(keys) != len(set(keys)):
        return None
    if not (comparison or incoming or outgoing or filtered):
        return None
    cards = [_read(k, ctx) for k in keys]
    if not all(cards):
        return None
    if comparison:
        return _render([], cards, arabic)
    return _relationships(root, ctx, cards, arabic, outgoing, filtered)


def selection_title(root, arabic, outgoing, done):
    """Stable heading shared with the backend text-history adapter."""
    if outgoing:
        if arabic:
            return f"التذاكر {'المنتهية' if done else 'المفتوحة'} اللي بيعطلها {root}:"
        return f"{'Finished' if done else 'Unfinished'} tickets blocked by {root}:"
    if arabic:
        return f"المعطلات المنتهية لـ {root}:" if done else f"التذاكر اللي لسه بتعطل {root}:"
    return f"{'Finished' if done else 'Unfinished'} blockers of {root}:"


def _relationships(root, ctx, cards, arabic, outgoing, filtered, *, done_only=False):
    lines = []
    rows = graph.get_all_relations(root, ctx)
    if rows is None or len(rows) >= graph.MAX_RESULTS:
        return None
    seen = set()
    for r in rows:
        if r.get('relation') != 'BLOCKS':
            continue
        if type(r.get('outgoing')) is not bool:
            return None
        if r['outgoing'] != outgoing:
            continue
        if r.get('restricted'):
            return None
        k = r.get('key')
        if r.get('incomplete'):
            if not filtered or not k or k.rsplit('-', 1)[0] not in ctx.allowed_projects:
                return None
            # Re-read under the same grants. Never use placeholder defaults.
            r = _filter_card(k, ctx)
            if not r:
                return None
        if (not k or k == root or k.rsplit('-', 1)[0] not in ctx.allowed_projects
                or not r.get('url') or not r.get('status') or not r.get('assignee')):
            return None
        if k in seen:
            return None
        seen.add(k)
        if filtered:
            item = r if r.get('fields_only') else (
                next((c for c in cards if c['key'] == k), None) or _filter_card(k, ctx))
            if not item or item['status'] != r['status'] or item['assignee'] != r['assignee']:
                return None
            category = str(item.get('status_category')).casefold()
            if category not in ('done', 'new', 'indeterminate', 'to do', 'in progress'):
                return None
            if (category == 'done') != done_only:
                continue
            if item not in cards:
                cards.append(item)
        else:
            cards.append(r)
        left, right = (root, k) if outgoing else (k, root)
        lines.append(f'{left} يعطل {right}' if arabic else f'{left} blocks {right}')
    if not lines:
        if filtered and outgoing:
            state = ("المنتهية" if done_only else "المفتوحة") if arabic else ("finished" if done_only else "unfinished")
            label = (f"مفيش تذاكر من فئة التذاكر {state} مسجل إن {root} بيعطلها." if arabic
                     else f"No {state} tickets recorded as blocked by {root}.")
            return _result([label], cards)
        if done_only:
            label = f"مفيش تذاكر منتهية مسجلة بتعطل {root}." if arabic else f"No finished blockers recorded for {root}."
            return _result([label], cards)
        if filtered and not outgoing:
            label = (f"مفيش تذاكر مفتوحة مسجلة بتعطل {root}." if arabic else
                     f"No unfinished blockers recorded for {root}.")
            return _result([label], cards)
        return None
    if filtered:
        lines.insert(0, selection_title(root, arabic, outgoing, done_only))
        lines.append('الحالة والمسؤول:' if arabic else 'Status and assignee:')
    return _render(lines, cards, arabic)


def _render(lines, cards, arabic):
    label = 'المسؤول' if arabic else 'Assignee'
    lines.extend(f"{c['key']}: {c['status']} • {label}: {c['assignee']}" for c in cards)
    return _result(lines, cards)
