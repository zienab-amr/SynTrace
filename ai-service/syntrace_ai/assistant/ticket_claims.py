"""Conservative checks for explicit Jira field claims in generated prose.

Source records must come from this request's scoped reads. This is a guard for
common assertions, not a verifier for arbitrary prose or historical events.
"""
import re

_KEY = re.compile(r'\b[A-Z][A-Z0-9_]*-\d+\b', re.I)
_STATUS = re.compile(
    r'^\s*(?:[:—-]\s*)?(?:(?:is|currently|is currently)\s+)?'
    r'(?:open|closed|done|resolved|blocked(?!\s+by\b)|reopened|pending|in progress|in review|to do|'
    r'اتقفلت?|et2afalet|et2aflet|مفتوحة?|مغلقة?|مقفولة?|قيد التنفيذ)\b', re.I)
_FIELD = re.compile(
    r'\b(?P<label>status|الحالة|حالته|حالتها|assigned to|assignee|المسؤول|المسئول|مسندة? إلى)'
    r'(?:\s+is\b)?\s*[:=]?\s+(?P<value>[^,.;!?\n،؛؟]{1,100})', re.I)
_COUNT = re.compile(r'(?<![\w.-])(\d+)\s+(?:blockers?\b|عوائق\b|عائق\b)', re.I)
_END = re.compile(r'\s+(?:and|but|with|و|والمسؤول|والحالة)\s+|\s+\(', re.I)


def norm(value):
    return ' '.join(str(value).casefold().split())


def consistent(text, records, flat=()):
    keys = list(_KEY.finditer(text))
    values = {norm(x) for x in flat if x}
    for i, key in enumerate(keys):
        row = records.get(key.group().upper(), {})
        part = text[key.end():keys[i+1].start() if i+1 < len(keys) else len(text)]
        def supported(field, value):
            if row.get(field):
                return norm(value) == norm(row[field])
            return len(keys) == 1 and norm(value) in values
        status = _STATUS.match(part)
        if status:
            value = re.sub(r'^[\s:—-]*(?:(?:is currently|is|currently)\s+)?', '', status.group(), flags=re.I)
            if norm(value) in ('اتقفل', 'اتقفلت', 'et2afalet', 'et2aflet'):
                value = 'closed'
            if not supported('status', value):
                return False
        for field in _FIELD.finditer(part):
            name = 'status' if norm(field['label']) in ('status', 'الحالة', 'حالته', 'حالتها') else 'assignee'
            value = _END.split(field['value'], maxsplit=1)[0].strip()
            if not supported(name, value):
                return False
        for count in _COUNT.finditer(part):
            blockers = row.get('blockers')
            if isinstance(blockers, (tuple, list)):
                if len(blockers) != int(count[1]):
                    return False
            elif len(keys) != 1 or norm(count.group()) not in values:
                return False
    return True


_RELATION = re.compile(rf'({_KEY.pattern})\s+(is blocked by|blocks)\s+({_KEY.pattern})', re.I)
_CLOSED = re.compile(rf'(?P<actor>[\w.-]+(?: [\w.-]+){{0,3}}?) (?:has )?closed (?P<key>{_KEY.pattern})', re.I)
_OWNER = re.compile(r'who (?:is assigned to|owns)|assignee|مين المسؤول|مين المسئول', re.I)
_RELEASE = re.compile(rf'{_KEY.pattern} (?:was|has been|is) (?:deployed|released|shipped) (?:to|on|in)\b', re.I)
_DELAY = re.compile(rf'{_KEY.pattern} (?:was|is|has been) delayed by \d+ (?:days?|hours?|weeks?)\b', re.I)
_AUTHOR = re.compile(r'\b(?:wrote|authored|made) (?:every |all |the |a )?commits?\b', re.I)
_APPROVAL = re.compile(rf'\bapproved {_KEY.pattern} [^.!?\n]{{0,60}}\bmeeting\b', re.I)


def agent_consistent(text, records, question, github, meetings):
    """Apply the same scoped checks to streaming and final agent replies."""
    text = text.replace('**', '').replace('`', '')
    if not consistent(text, records):
        return False
    for left, relation, right in _RELATION.findall(text.upper()):
        target, blocker = (right, left) if relation == 'BLOCKS' else (left, right)
        if (blocker in records.get(target, {}).get('blocks', ())
                and target not in records.get(blocker, {}).get('blocks', ())):
            return False
        known = records.get(target, {}).get('blockers')
        if isinstance(known, (list, tuple)):
            keys = {str(v.get('key') if isinstance(v, dict) else v).upper() for v in known}
            if blocker not in keys:
                return False
    for match in _CLOSED.finditer(text):
        actors = records.get(match['key'].upper(), {}).get('closed_by', ())
        if norm(match['actor']) not in actors:
            return False
    # A short name has no issue reference of its own. Bind it to the question.
    asked = {k.upper() for k in _KEY.findall(question)}
    if len(asked) == 1 and _OWNER.search(question) and re.fullmatch(
            r"[\w'-]+(?: [\w'-]+){0,3}[.!]?", text.strip()) and not _KEY.search(text):
        name = norm(text.strip().rstrip('.!'))
        if not re.match(r"(?:unknown|not |no |i |cannot |unable |غير |لا |مش |مفيش )", name):
            return name == norm(records.get(next(iter(asked)), {}).get('assignee') or '')
    if not github and _AUTHOR.search(text):
        return False
    if not meetings and _APPROVAL.search(text):
        return False
    # Jira snapshots contain neither deployment records nor measured schedule slips.
    return not (_RELEASE.search(text) or _DELAY.search(text))
