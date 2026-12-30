"""Reconcile sealed transcript windows before review. No model-generated segment IDs."""
import re
from collections import defaultdict

from syntrace_ai.meetings.errors import MeetingError
from syntrace_ai.meetings.text import (EMAIL_MASK, MASK, MAX_EVIDENCE_CHARS, MIN_EVIDENCE_CHARS,
                                      content_words, normalize)


def sentence_spans(text):
    """Map a short, sealed transcript to original words and 1-based segment lines.

    Don't truncate long utterances or expose display names as possible assignees.
    Fall back to the general extractor if the transcript doesn't fit this contract.
    """
    spans = {}
    for line, row in enumerate(text.split("\n"), 1):
        label, sep, words = row.partition(": ")
        if not sep or not label.strip() or len(label) > 40:
            return {}
        for sentence in re.split(r"(?<=[.!?؟])\s+", words.strip()):
            if not sentence or len(sentence) > MAX_EVIDENCE_CHARS or len(spans) >= 80:
                return {}
            spans[len(spans) + 1] = (line, sentence)
    return spans


def resolve_span(raw, spans):
    """A model index alone cannot establish provenance. Require its words there too."""
    key, anchor = raw.get("span"), raw.get("anchor")
    if type(key) is not int or key not in spans or not isinstance(anchor, str):
        return None, None
    line, sentence = spans[key]
    phrase = normalize(anchor)
    if (len(phrase) < MIN_EVIDENCE_CHARS or len(phrase.split()) < 2
            or f" {phrase} " not in f" {normalize(sentence)} "
            or MASK in sentence or EMAIL_MASK in sentence):
        return None, None
    return line, sentence


def explicit_exclusion(sentence):
    """Only an unqualified statement of exclusion, never a question or negated claim."""
    if not sentence or re.search(r"[?؟]|\b(?:if|whether|not|never|مش|لو|هل|ليس)\b", sentence, re.I):
        return False
    return bool(re.search(r"\b(?:is|are|remains?) out of scope[.!]?$|"
                          r"\b(?:خارج (?:النطاق|نطاق العمل)|بر[اه] (?:السكوب|النطاق))[.!]?$",
                          sentence.strip(), re.I))


_OBLIGATION = re.compile(
    r"\b(?:must|shall|needs?|necessary|required|requires?|agreed|should|have to|has to|"
    r"لازم|مطلوب|ضروري|يجب|محتاج\w*|عايز\w*|عاوز\w*|نحتاج|اتفقنا|المفروض|ينبغي|طلبات?|يلزم)\b")
_TENTATIVE = re.compile(r"\b(?:maybe|perhaps|we could|you can|might|ممكن|يمكن|احتمال)\b")
_QUESTION = re.compile(
    r"\b(?:who|what|why|when|how|which|whether|unclear|undecided|unknown|unresolved|confirm|"
    r"هل|ليه|مين|امتي|ازاي|ايه|فين|كام|لسه|مش واضح|محتاجين نتاكد)\b")
_DIRECTIVE = re.compile(
    r"\b(?:(?:we|you) (?:must|need to|have to)|(?:لازم|ضروري|محتاجين|يجب ان) (?:ان )?[نت]\w+)\b")


_AGREEMENT = re.compile(
    r"^(?:we (?:have )?(?:agreed|decided)(?: that| to)?|اتفقنا(?: علي)?(?: ان)?|قررنا(?: ان)?) ")
_RESERVATION = re.compile(
    r"\b(?:if|unless|whether|pending|only if|except|subject to|but|until|later|instead|postpone\w*|"
    r"defer\w*|cancel\w*|revoke\w*|retract\w*|exclude\w*|out of scope|no longer|"
    r"لو|اذا|بس|لكن|بشرط|اجلنا|الغينا|خارج النطاق)\b")


def explicit_agreement(item, transcript):
    """Use agreement from checked speech only, never infer it from a generated story."""
    if item["type"] != "requirement" or item.get("needs_review"):
        return False
    quote = item["evidence"]
    words = normalize(quote)
    marker = _AGREEMENT.match(words)
    if not marker or "?" in quote or "؟" in quote:
        return False
    claim = normalize(item["text"])
    for value in (words, claim):
        if _TENTATIVE.search(value) or _NEGATIVE.search(value) or _RESERVATION.search(value):
            return False
    # Only repair an omitted scope label if the extract preserves the source capability.
    body = words[marker.end():]
    terms = content_words(body)
    extracted = content_words(_AGREEMENT.sub("", claim))
    if len(terms) < 2 or not extracted or not extracted <= terms or len(extracted) < .7 * len(terms):
        return False
    # Another turn may retract or question the same commitment.
    for turn in re.split(r"(?<=[.!?؟])\s+|\n", transcript):
        turn = turn.partition(": ")[2] or turn
        other = normalize(turn)
        if other == words or not terms.intersection(content_words(other)):
            continue
        if (_NEGATIVE.search(other) or _RESERVATION.search(other) or _TENTATIVE.search(other)
                or re.search(r"[?؟]", turn)):
            return False
    return True


def check_commitment(item):
    """Reject an invented commitment even if the model copied a real sentence."""
    quote = item["evidence"]
    source = normalize(quote)
    claim = normalize(item["text"])
    kind = item["type"]
    if explicit_exclusion(quote):
        item.update(type="decision", owner=None, due=None, explicit_exclusion=True)
        if not explicit_exclusion(item["text"]):
            item.update(text=quote, needs_review=True)
        return True
    if kind == "open_question" and not (_QUESTION.search(source) or re.search(r"[?؟]", quote)):
        return False
    if kind == "requirement" and _OBLIGATION.search(claim) and not _OBLIGATION.search(source):
        # The model turned an ambiguous future statement into a must-have.
        if re.search(r"\b(?:he|she|it) will\b|\b(?:هيكون|هيبقي|حيكون|هيبقا|سيكون)\b", source):
            return False
    if (kind == "action_item" and not item["owner"] and not item["due"]
            and _TENTATIVE.search(source) and not _OBLIGATION.search(source)):
        return False
    # An obstacle can include a direct repair instruction. Both the utterance
    # and the extracted sentence must describe an obligation to act.
    if kind == "blocker" and _DIRECTIVE.search(source) and not _NEGATIVE.search(source):
        repair = re.search(r"\b(?:fix|resolve|repair|correct|نصلح|نحل|نعالج|اصلاح)\b", source)
        if repair or (_OBLIGATION.search(claim) and not _NEGATIVE.search(claim)):
            item["type"] = "action_item"
            if repair and not re.search(r"\b(?:fix|resolv|repair|correct|address)\w*\b", claim):
                item["text"] = ("Fix the reported issue — " + item["text"])[:400]
    return True


def checked_summary(items, scope):
    """Summarize short reviews from their checked items so a task isn't silently dropped."""
    if not 1 <= len(items) <= 7:
        return None
    lines = []
    for item in items:
        body = item["text"].strip()
        if item["id"] in scope.get("out_of_scope", ()):
            if not explicit_exclusion(body):
                body = "Out of scope — " + body
        elif item.get("needs_review") or item["id"] in scope.get("open", ()):
            body = "For review — " + body
        elif item["type"] == "action_item":
            if item.get("owner") and normalize(item["owner"]) not in normalize(body):
                body = item["owner"] + " — " + body
            if item.get("due") and normalize(item["due"]) not in normalize(body):
                body = body.rstrip(".") + " (due " + item["due"] + ")"
        lines.append(body if body.endswith((".", "?", "!", "؟")) else body + ".")
    summary = " ".join(lines)
    return summary if len(summary) <= 800 else None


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
        for name in ("route", "fallback", "span_version"):
            if part_meta.get(name):
                meta[name] = part_meta[name]
        if len(text) == len(source["text"]):
            meta.update(part_meta)
        elif part_meta.get("rejected"):
            # Keep diagnostics bounded across windows and never carry raw quotes here.
            counts = meta.setdefault("window_rejections", defaultdict(int))
            for row in part_meta["rejected"]:
                counts[row["reason"]] += 1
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
    excluded = [i["id"] for i in items if i.get("explicit_exclusion") and i["id"] not in conflicts]
    if not conflicts and not excluded:
        return
    blocked = set(conflicts + excluded)
    scope = analysis.setdefault("scope", {})
    for section in ("agreed", "out_of_scope", "open"):
        scope[section] = [key for key in scope.get(section, []) if key not in blocked]
    scope["open"].extend(conflicts)
    scope["out_of_scope"].extend(excluded)
    analysis["drafts"] = [d for d in analysis.get("drafts", []) if d["item_id"] not in blocked]


def resolved_items(items):
    """When a reviewer drops one alternative, don't flag the survivor forever."""
    values = defaultdict(set)
    for item in items:
        for field, value in _claims(item):
            values[field].add(value)
    return [item["uid"] for item in items
            if not any(len(values[field]) > 1 for field, _ in _claims(item))]
