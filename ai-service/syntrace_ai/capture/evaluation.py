"""Bounded per-provider counters. Live meetings never retain text or speaker IDs."""

import math
import re
from collections import Counter, deque


def tokens(value):
    text = value.casefold().replace("ـ", "")
    text = re.sub("[أإآٱ]", "ا", text)
    text = re.sub("[\u064b-\u065f]", "", text)
    return re.findall(r"[a-z]+|[ء-ي]+|\d+", text)


def wer(reference, actual):
    return token_error(tokens(reference), tokens(actual))


def token_error(a, b):
    # Linear space. Keep comparison input bounded even if a recognizer loops.
    if not a or len(a) * len(b) > 4_000_000:
        return None
    prev = list(range(len(b) + 1))
    for i, word in enumerate(a, 1):
        row = [i]
        for j, other in enumerate(b, 1):
            row.append(min(row[-1] + 1, prev[j] + 1, prev[j - 1] + (word != other)))
        prev = row
    return round(prev[-1] / len(a), 5)


def review(gold, observed):
    if gold is None or observed is None:
        return None
    for values in (gold, observed):
        if not isinstance(values, list) or any(not isinstance(x, str) or not x.strip() for x in values):
            raise ValueError("Expected label arrays")
    matched = sum((Counter(gold) & Counter(observed)).values())
    return dict(
        precision=round(matched / len(observed), 5) if observed else None,
        recall=round(matched / len(gold), 5) if gold else None,
    )


def quality(transcript, reference, name):
    gold = tokens(reference.get("text", ""))
    actual = tokens(transcript)
    result = {"wer": token_error(gold, actual)}
    # Script recall alone cannot distinguish a correct transcription from a translation.
    for field, regex in (("arabicScriptWer", "[ء-ي]+"), ("latinScriptWer", "[a-z]+")):
        result[field] = token_error(
            [w for w in gold if re.fullmatch(regex, w)], [w for w in actual if re.fullmatch(regex, w)]
        )
    words = set(tokens(re.sub(r"(?i)\blog[ -]out\b", "logout", transcript)))
    terms = reference.get("terms", [])
    if not isinstance(terms, list) or any(not isinstance(t, str) or len(tokens(t)) != 1 for t in terms):
        raise ValueError("Use single-word terms")
    if terms:
        result["termsMatched"] = sum(tokens(t)[0] in words for t in terms)
        result["termsExpected"] = len(terms)
    labels = reference.get("observed", {}).get(name, {})
    for field in ("requirements", "tasks"):
        result[field] = review(reference.get("expected", {}).get(field), labels.get(field))
    return result


class Report:
    def __init__(self, names, *, collect=False):
        self.delays = {name: deque(maxlen=4096) for name in names}
        self.total = Counter()
        self.words = Counter()
        self.segments = Counter()
        self.failures = Counter()
        self.text = {name: [] for name in names} if collect else None

    def audio(self, name, size):
        self.total[name] += size

    def failure(self, name):
        self.failures[name] += 1

    def final(self, name, text, end, delay):
        self.delays[name].append(delay)
        self.words[name] += len(tokens(text))
        self.segments[name] += 1
        if self.text is not None:
            self.text[name].append(text)

    def summary(self, reference=None):
        results = {}
        for name, values in self.delays.items():
            ordered = sorted(values)

            def percentile(q, ordered=ordered):
                return ordered[math.ceil(q * len(ordered)) - 1] if ordered else None

            seconds = self.total[name] / 32000
            rate = (reference or {}).get("usdPerMinute", {}).get(name)
            if rate is not None and (
                type(rate) not in (int, float) or not math.isfinite(rate) or rate < 0
            ):
                raise ValueError("Invalid rate")
            row = dict(
                audioSeconds=round(seconds, 4),
                segments=self.segments[name],
                words=self.words[name],
                failures=self.failures[name],
                p50Ms=percentile(0.5),
                p95Ms=percentile(0.95),
                estimatedUsd=round(seconds * rate / 60, 6) if rate is not None else None,
            )
            if reference and self.text is not None and seconds:
                row.update(quality(" ".join(self.text[name]), reference, name))
            results[name] = row
        return results
