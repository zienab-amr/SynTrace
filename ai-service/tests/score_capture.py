"""Offline evaluation on human-aligned utterances. Emit only aggregate metrics."""
import json
import math
import re
import sys
from collections import Counter


def distance(expected, actual):
    previous = list(range(len(actual) + 1))
    for i, token in enumerate(expected, 1):
        row = [i]
        for j, heard in enumerate(actual, 1):
            row.append(min(row[-1]+1, previous[j]+1, previous[j-1]+(token != heard)))
        previous = row
    return previous[-1]


def score(rows):
    words = errors = 0
    times = []
    counts = {kind: Counter() for kind in ("suggestions", "requirements")}
    for row in rows:
        ref, output = (re.findall(r"\w+", row[k].casefold()) for k in ("reference", "transcript"))
        words += len(ref)
        errors += distance(ref, output)
        delay = row.get("latencyMs")
        if delay is not None:
            if type(delay) not in (int, float) or not math.isfinite(delay) or delay < 0:
                raise ValueError("invalid latency")
            times.append(delay)
        for kind, count in counts.items():
            gold, found = row[kind]["expected"], row[kind]["observed"]
            if any(not isinstance(values, list) or any(not isinstance(v, str) or not v.strip()
                   for v in values) for values in (gold, found)):
                raise ValueError("invalid review labels")
            count.update(tp=sum((Counter(gold) & Counter(found)).values()), gold=len(gold), found=len(found))
    times.sort()
    def ratio(a, b):
        return round(a/b, 5) if b else None
    result = dict(referenceWords=words, wordErrorRate=ratio(errors, words), latencySamples=len(times))
    for p in (50, 95):
        result[f"p{p}Ms"] = times[math.ceil(len(times)*p/100)-1] if times else None
    for kind, count in counts.items():
        result[kind] = dict(precision=ratio(count["tp"], count["found"]), recall=ratio(count["tp"], count["gold"]))
    return result


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8-sig") as data:
        print(json.dumps(score(json.loads(line) for line in data if line.strip()), indent=2))
