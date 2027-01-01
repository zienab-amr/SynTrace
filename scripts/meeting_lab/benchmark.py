"""Measure local models against synthetic captions without any speech credentials or customer data."""
import json
import os
import sys
import time
from pathlib import Path
from types import SimpleNamespace

import requests

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parents[1] / "ai-service")]
from copilot import CASES, judge, indicators
from mixed import SPEECH
from syntrace_ai.meetings.session import LiveSessions
from syntrace_ai.assistant.llm_client import live_format


def report(**data):
    print("LAB", json.dumps(data, separators=(",", ":")), flush=True)


class Session:
    """Minimal in-memory read/write port for the offline model benchmark."""
    def __init__(self):
        self.state = dict(uid="demo", project_key="DEMO", status="live", lines_seen=0)

    def __call__(self, query, **values):
        if "RETURN l {.*} AS l" in query:
            return [{"l": self.state.copy()}]
        if "SET l.lines_seen" in query:
            self.state.update(lines_seen=values["seen"], suggestions=values["given"],
                              keys=values["keys"], partial=values.get("partial"))
            return []
        raise ValueError("Unexpected query")


def predict(prompt):
    start = time.monotonic()
    response = requests.post("http://127.0.0.1:11434/api/chat", timeout=180, json=dict(
        model="qwen3:4b-instruct", messages=[dict(role="user", content=prompt)], stream=False, format=live_format(prompt),
        options={"temperature": 0, "num_ctx": 8192}))
    response.raise_for_status()
    data = response.json()
    report(prompt=data.get("prompt_eval_count"), output=data.get("eval_count"), ms=round((time.monotonic()-start)*1000))
    value = data["message"]["content"]
    output = json.loads(value)
    if "suggestions" not in output:
        report(decisions=[(k, v.get("kind"), indicators(v.get("text", ""))) for k, v in output.items()
                          if k[1:].isdigit() and isinstance(v, dict)])
    return value


CTX = SimpleNamespace(tenant_id="lab", allowed_projects=["DEMO"])
REQ = dict(uid="lab-log", text="Audit logs must be retained for 90 days.", status="active",
           changes=[dict(meeting="Kickoff", meeting_date="2026-01-02")])
Q = dict(uid="lab-pay", text="Which payment methods should checkout support?", meeting="Kickoff", date="2026-01-02")


def create():
    return LiveSessions(Session(), predict, lambda c, q, p: [REQ] if "audit" in q.lower() else [],
                        lambda c, p: [Q])


def check(pairs):
    session = create()
    lines, hits, durations = [], [], []
    for wave in pairs:
        segments = {}
        for i in wave:
            words = " ".join(SPEECH[i]) if len(wave) == 2 else CASES[i][0]
            lines.append(("Mona", "Nora", "Omar")[i % 3] + " Lab: " + words)
            segments[i] = {len(lines): words}
        start = time.monotonic()
        fresh = session.assist(CTX, "s", "\n".join(lines))["suggestions"]
        durations.append(round((time.monotonic() - start)*1000))
        for row in fresh:
            if row["ref"]:
                row["ref"]["id"] = row["ref"]["uid"]
        matched = [i for i in wave if any(judge(row, CASES[i], segments[i]) for row in fresh)]
        hits.extend(matched)
        report(wave=wave, passed=matched, actual=[(r["kind"], r["lines"], indicators(r["text"])) for r in fresh])
    report(firstWave=pairs[0], waveMs=durations, meanMs=round(sum(durations)/len(durations)))
    if len(pairs) == len(CASES):
        start = time.monotonic()
        result = session.wrap_up(CTX, "s", "\n".join(lines))["suggestions"]
        report(wrapMs=round((time.monotonic()-start)*1000), returned=[r["kind"] for r in result])
    return len(hits) == len(CASES)


def wrap():
    session = create()
    transcript = "Client: We need to back up the database automatically."
    found = session.wrap_up(CTX, "s", transcript)["suggestions"]
    ok = any(r["kind"] in ("ask_client", "missing") and r["lines"] == [1] and r["quote"] for r in found)
    report(wrapUnseen=ok, actual=[(r["kind"], r["lines"]) for r in found])
    return ok


if __name__ == "__main__":
    os.environ.update(MEETING_SESSION_PROVIDER="ollama", MEETING_EXTRACT_PROVIDER="ollama")
    checks = [check([(0, 1), (2, 3), (4, 5)]), check([(1, 0), (3, 2), (5, 4)]), wrap(), check([(i,) for i in range(6)])]
    report(checks=checks)
    sys.exit(0 if all(checks) else 1)
