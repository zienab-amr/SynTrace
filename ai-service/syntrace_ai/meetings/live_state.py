"""Meeting-local resolution ledger. Never update project history before review."""
import json
import re

from . import text as tx

_LIMIT = 64
_QUESTION = re.compile(r"[?؟]|^(?:who|when|which|how|هل|مين|امتى)\b", re.I)
_REOPEN = re.compile(r"\b(?:reopen|reconsider|undecided|unresolved|نراجع تاني|نعيد فتح|لسه ماقررناش)\b", re.I)
_VETO = re.compile(r"^(?:(?:no|actually|لا|لأ)[،,.! ]+)?(?:cancel|withdraw|i veto|i withdraw|do not proceed|الغوا|ألغوا|برفض|بسحب|بلاش)\b", re.I)
_APPROVAL = re.compile(r"\b(?:i approve|we approve|i hereby agree|قراري|اعتمدوا|موافق|وافقت)\b", re.I)
_PRIOR = re.compile(r"\b(?:already|previously|yesterday|last|ago|قبل كده|سابقا|امبارح|اللي فات|بالفعل)\b", re.I)
_CHOICE = re.compile(r"\b(?:undecided|torn|can.t decide|unsure|محتار[هة]?|مش عارف[هة]?)\b", re.I)


def body(line):
    return line.partition(": ")[2].strip() or line.strip()


def related(a, b):
    left, right = tx.content_words(a), tx.content_words(b)
    return len(left & right) >= min(2, len(left), len(right)) and bool(left & right)


class Ledger:
    def __init__(self, session):
        self.closed = {entry["id"]: entry for entry in
                       (json.loads(s) for s in session.get("resolutions") or [])}

    def questions(self, questions, lines):
        for question in questions:
            uid = question["uid"]
            if uid in self.closed and any(_REOPEN.search(line) and related(question["text"], line)
                                          for line in lines):
                del self.closed[uid]
        return [q for q in questions if q["uid"] not in self.closed]

    def observe(self, refs, lines, start, reported=()):
        """A model may nominate evidence but cannot close an unrelated question."""
        for label, ref in refs.items():
            if ref["type"] != "open_question":
                continue
            uid = ref["uid"]
            for i, raw in enumerate(lines, start):
                text = body(raw)
                if not related(ref["text"], text):
                    continue
                if _REOPEN.search(text):
                    self.closed.pop(uid, None)
                    continue
                if _QUESTION.search(text) or _CHOICE.search(text):
                    continue
                if isinstance(reported, list) and any(
                    isinstance(r, dict) and r.get("ref") == label and type(r.get("line")) is int
                    and r["line"] == i for r in reported
                ):
                    self.closed[uid] = dict(id=uid, line=i, evidence=text[:300])

    def dump(self):
        return [json.dumps(v, ensure_ascii=False) for v in list(self.closed.values())[-_LIMIT:]]

    def keep(self, card, lines, first):
        ref = card.get("ref") or {}
        if card["kind"] == "reminder":
            if ref.get("uid") in self.closed:
                return False
            topic = ref.get("text") or ""
            # A lexical veto cannot validate a translation. Keep the model's
            # scoped reference when scripts differ.
            for line in lines:
                spoken = body(line)
                if (bool(re.search("[ء-ي]", topic)) != bool(re.search("[ء-ي]", spoken))
                        or tx.content_words(topic) & tx.content_words(spoken)):
                    return True
            return False
        quote = card.get("quote") or ""
        if card["kind"] == "unverified" and _APPROVAL.search(quote) and not _PRIOR.search(quote):
            return False
        positions = [n - first for n in card.get("lines", ()) if 0 <= n - first < len(lines)]
        if not positions:
            return True
        last = max(positions)
        # A later explicit veto of this action takes precedence over a proposal.
        if card["kind"] in ("risk", "conflict", "ask_client", "missing"):
            if card["kind"] == "conflict" and _VETO.search(body(quote)):
                return False
            for j in range(last + 1, len(lines)):
                later = body(lines[j])
                if _VETO.search(later) and (related(quote, later) or
                        (j == last + 1 and re.search(r"\b(?:that|this|it|ده|دي|طلب)\b", later, re.I))):
                    return False
        # Prevent an unrelated named entity elsewhere in the window migrating
        # into a suggestion. Allow the adjacent utterance to resolve anaphora.
        context = " ".join(lines[max(0, last - 1):last + 1]) + " " + (ref.get("text") or "")
        # Only examine mid-sentence words. Uppercase sentence starters in a
        # verified comparison template are not evidence of a topic switch.
        for name in re.findall(r"(?<=[a-z] )\b[A-Z][a-z]{2,}\b", card["text"]):
            if name not in context and any(name in line for line in lines):
                return False
        return True

    def filter(self, cards, lines, first):
        return [card for card in cards if self.keep(card, lines, first)]
