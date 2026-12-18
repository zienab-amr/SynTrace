"""Conservative checks for explicit Jira field claims in generated prose.

Source records must come from this request's scoped reads. This is a guard for
common assertions, not a verifier for arbitrary prose or historical events.
"""
import re

_KEY = re.compile(r'\b[A-Z][A-Z0-9_]*-\d+\b', re.I)
_STATUS = re.compile(
    r'^\s*(?:[:—-]\s*)?(?:(?:is|currently|is currently)\s+)?'
    r'(?:open|closed|done|resolved|blocked(?!\s+by\b)|reopened|pending|in progress|in review|to do|'
    r'مفتوحة?|مغلقة?|مقفولة?|قيد التنفيذ)\b', re.I)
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
