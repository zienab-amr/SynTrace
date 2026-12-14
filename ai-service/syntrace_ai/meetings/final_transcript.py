"""Reconcile sealed transcript windows before review. No model-generated segment IDs."""
import re
from collections import defaultdict

from syntrace_ai.meetings.errors import MeetingError
from syntrace_ai.meetings.text import normalize


def windows(lines, budget):
    """Keep segment boundaries and one context line when it fits."""
    start = 0
    while start < len(lines):
        end, size = start, 0
        while end < len(lines):
            cost = len(lines[end]) + int(end > start)
            if end > start and size + cost > budget:
                break
            size += cost
            end += 1
        yield start, "\n".join(lines[start:end])
        if end == len(lines):
            break
        overlap = end > start + 1 and len(lines[end-1]) + 1 + len(lines[end]) <= budget
        start = end - int(overlap)


_NEGATIVE = re.compile(r"\b(?:(?:(?:do|does|did) )?not|don t|doesn t|never|no|لا|لن|مش|بدون|عدم)\b")
_SWITCH = re.compile(r"\b(?:enable|disable|enabled|disabled|allow|disallow|allowed|disallowed|"
                     r"تفعيل|تعطيل|السماح|منع)\b")
_OFF = {"disable", "disabled", "disallow", "disallowed", "تعطيل", "منع"}
_LIMIT = re.compile(r"\b(\d+)\s*(?=minutes?|hours?|days?|seconds?|mb|gb|users?|"
                    r"دقايق|دقائق|ساعات|ايام|ثواني|مستخدمين)\b")


def _claims(item):
    """Compare like subjects only. Flag possible discrepancies, never decide a winner."""
    text = normalize(item["text"])
    for field in ("owner", "due"):
        if item.get(field):
            yield (field, text), normalize(item[field])
    limit = _LIMIT.search(text)
    if limit and not _LIMIT.search(text, limit.end()):
        yield ("limit", _LIMIT.sub("# ", text)), int(limit[1])
    switch = _SWITCH.search(text)
    if switch and not _SWITCH.search(text, switch.end()):
        stem = _SWITCH.sub("switch", text)
        off = switch[0] in _OFF
    else:
        stem, off = text, False
    topic = " ".join(_NEGATIVE.sub("", stem).split())
    if len(topic.split()) >= 2:
        yield ("polarity", topic), off != bool(_NEGATIVE.search(text))


def extract(source, budget, read, meta):
    lines = source["text"].split("\n")
    ids = source["segment_ids"]
    if len(lines) != len(ids) or len(set(ids)) != len(ids) or source["transcript_through"] != len(ids):
        raise MeetingError("stored transcript sequence mismatch", 409)
    merged, claims, rejected = {}, defaultdict(dict), 0
    for offset, text in windows(lines, budget):
        part_meta = {"paged": True}
        items, bad = read(text, part_meta)
        rejected += bad
        for name in ("route", "fallback"):
            if part_meta.get(name):
                meta[name] = part_meta[name]
        if len(text) == len(source["text"]):
            meta.update(part_meta)
        last = offset + text.count("\n") + 1
        for item in items:
            numbers = [offset + n for n in item.get("lines", [])]
            if not numbers or any(n <= offset or n > last for n in numbers):
                rejected += 1
                continue
            item["lines"] = numbers
            identity = (item["type"], normalize(item["text"]), normalize(item.get("owner")),
                        normalize(item.get("due")))
            if identity in merged:
                previous = merged[identity]
                previous["lines"] = sorted(set(previous["lines"]).union(numbers))
                previous["needs_review"] |= item["needs_review"]
                continue
            merged[identity] = item
            if item["type"] in ("requirement", "decision", "action_item"):
                for field, value in _claims(item):
                    group = claims[field]
                    other = next((v[0] for k, v in group.items() if k != value), None)
                    if other:
                        item["conflict_line"] = other["lines"][0]
                        if len(group) == 1:
                            for sibling in next(iter(group.values())):
                                sibling.setdefault("conflict_line", numbers[0])
                    group.setdefault(value, []).append(item)
    for item in merged.values():
        item["segment_ids"] = [ids[n-1] for n in item["lines"]]
    return list(merged.values()), rejected


def flag_conflicts(items):
    for item in items:
        if item.get("conflict_line"):
            item.setdefault("prior_relation", item.get("relation"))
            item.setdefault("prior_note", item.get("relation_note"))
            item.update(needs_review=True, relation="conflict",
                        relation_note=f"Check against transcript line {item['conflict_line']} before approval.")


def review_scope(items, analysis):
    """Keep conflicts open even if the planner is unavailable or proposed a draft."""
    flag_conflicts(items)
    conflicts = [i["id"] for i in items if i.get("conflict_line")]
    if not conflicts:
        return
    blocked = set(conflicts)
    scope = analysis.setdefault("scope", {})
    for section in ("agreed", "out_of_scope", "open"):
        scope[section] = [key for key in scope.get(section, []) if key not in blocked]
    scope["open"].extend(conflicts)
    analysis["drafts"] = [d for d in analysis.get("drafts", []) if d["item_id"] not in blocked]


def resolved_items(items):
    """When a reviewer drops one alternative, don't flag the survivor forever."""
    values = defaultdict(set)
    for item in items:
        for field, value in _claims(item):
            values[field].add(value)
    return [item["uid"] for item in items
            if not any(len(values[field]) > 1 for field, _ in _claims(item))]
