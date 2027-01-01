"""Reuse fully cited, still-open local prompts on a short sealed call.

No inferred decisions, assignments, agreements or drafts. One uncovered turn, an
edit, a dismissal or a mixed commitment routes the entire call to regular extraction.
"""
import json
import re

from syntrace_ai.meetings import text as tx
from syntrace_ai.meetings.live_cues import suggest

_TYPES = {"missing": "requirement", "ask_client": "open_question", "reminder": "open_question",
          "conflict": "requirement", "unverified": "open_question", "risk": "blocker"}
_MIXED = re.compile(r"\b(?:will|shall|agreed|decided|assigned|by (?:next|tomorrow|monday|tuesday|wednesday|"
                    r"thursday|friday)|owner|deadline|out of scope|also|then|and|but|except|"
                    r"decide[d]? to|تقرر|لازم|بكره|خارج النطاق|هنعمل|وافقنا)\b", re.I)


def covered(text, given, dismissed=()):
    lines = text.split("\n")
    if not 1 <= len(lines) <= 7 or len(text) > 1800 or dismissed:
        return None
    accepted = []
    for n, line in enumerate(lines, 1):
        name, sep, quote = line.partition(": ")
        if (not sep or not name.strip() or len(name) > 40 or _MIXED.search(quote)
                or tx.MASK in quote or tx.EMAIL_MASK in quote or not tx.MIN_EVIDENCE_CHARS <= len(quote) <= 240):
            return None
        matches = [g for g in given if g.get("lines") == [n] and g.get("quote") == quote]
        if len(matches) != 1:
            return None
        card, = matches
        ref = card.get("ref")
        refs = {ref["label"]: ref} if ref and ref.get("label") else {}
        cue = suggest(quote, refs, lines[:n-1])
        if not cue or cue["kind"] != card.get("kind") or cue["text"] != card.get("text"):
            return None
        if cue["kind"] not in _TYPES or (ref and cue["kind"] not in ("conflict", "reminder")):
            return None
        accepted.append(card)
    return accepted


def open_items(source, query, validate):
    ids, text = source.get("segment_ids"), source["text"]
    if (not source.get("live_session") or source.get("capture_incomplete") is not False or not ids
            or len(ids) > 7 or source["source_type"] != "online" or len(text) > 1800):
        return None
    rows = query("""
        MATCH (l:LiveSession {tenant_id:$tenant, project_key:$project, source_id:$source, status:'ended'})
        WHERE l.processed=$n AND l.transcript_through=$n
        RETURN l.suggestions AS cards, l.dismissed AS dismissed LIMIT 2""",
        tenant=source["tenant_id"], project=source["project_key"], source=source["source_id"], n=len(ids))
    if len(rows) != 1:
        return None
    try:
        cards = covered(text, [json.loads(x) for x in rows[0]["cards"]], rows[0]["dismissed"])
    except (TypeError, KeyError, ValueError, AttributeError):
        return None
    if not cards:
        return None
    items, seen = [], set()
    index = tx.evidence_index(text)
    for card in cards:
        kind, quote = card["kind"], card["quote"]
        body = quote.rsplit(". ", 1)[-1]
        if kind == "reminder":
            body = "Revisit the unresolved question — " + body
        elif kind in ("ask_client", "unverified"):
            body = card["text"]
        raw = dict(type=_TYPES[kind], text=body, evidence=quote, needs_review=True)
        item, _ = validate(raw, index)
        if not item or tx.evidence_lines(quote, text) != card["lines"] or tx.normalize(body) in seen:
            return None
        seen.add(tx.normalize(body))
        item.update(lines=card["lines"], live_kind=kind)
        if item["type"] == "requirement":
            question = card["text"] if kind == "missing" else "Which limit applies to this requirement?"
            item.update(clarity="unclear", clarify_question=question)
        if kind == "conflict":
            item["live_conflict"] = card["ref"]["text"]
        items.append(item)
    return items
