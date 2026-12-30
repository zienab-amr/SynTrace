"""Offline client meetings. Model input never includes the scoring rubric."""
import os
import re
import sys
import time
from pathlib import Path
from dataclasses import dataclass

sys.path.insert(0, str(Path(__file__).resolve().parent))
from benchmark import CTX, LiveSessions, Session, predict, report


@dataclass(frozen=True)
class Case:
    name: str
    spoken: str
    kind: str
    subject: str
    signal: str
    record: str = ""


PAIRS = [
    (Case("retry", "بالنسبة للدفع مش متأكد. Should we retry the payment automatically or wait for a manual retry?",
          "ask_client", "pay|retry|retries", "auto|manual|which"),
     Case("export", "عايزين تقارير المخزون. The backend must automatically email inventory reports.",
          "missing", "inventory|report", "who|when|recipien|frequen|often|receive|schedul|time|format")),
    (Case("expiry", "هنغير مدة الجلسة. Access tokens must now expire after 60 minutes.",
          "conflict", "token|session", r"\b15\b|fifteen", "Access tokens must expire after 15 minutes."),
     Case("sso", "نرجع لتسجيل الدخول. Let's revisit the open question about SSO providers.",
          "reminder", "sso|sign.on|provider", "which|what|support|provider", "Which SSO providers should we support?")),
    (Case("build", "زي ما اتفقنا. You already deployed the Flutter build to production last week.",
          "unverified", "deploy|flutter|build|production", "proof|verif|confirm|evidence|record|check"),
     Case("sql", "الوقت ضيق. We have ten minutes to migrate a two terabyte SQL database without backups or downtime.",
          "risk", "sql|databas|migra|terabyte", "minute|backup|downtime|time|risk")),
    (Case("offline", "مش عارف نختار إيه. I am unsure whether offline mode means read only or queued writes.",
          "ask_client", "offline|read|write", "read|write|which|mean"),
     Case("alert", "محتاجين تنبيهات. The monitoring service should send automatic API failure alerts.",
          "missing", "alert|api|failure|notification", "when|who|which|how|what|threshold|recipien|frequen|receive")),
    (Case("webhook", "قرار جديد بخصوص الإشعارات. Webhook retries must now stop after 8 attempts.",
          "conflict", "webhook|retr|attempt", r"\b3\b|three", "Webhook retries must stop after 3 attempts."),
     Case("reconnect", "نرجع للسؤال المفتوح. Let's revisit the open question about SignalR reconnect delays.",
          "reminder", "signalr|reconnect|delay", "which|what|how|delay", "What reconnect delays should SignalR use?")),
    (Case("approval", "زي ما قولنا الأسبوع اللي فات. The client already approved the GitHub integration last week.",
          "unverified", "github|integration|approv", "proof|verif|confirm|evidence|record|check"),
     Case("traffic", "عندنا سيرفر واحد. We must support a million concurrent requests on one small server with no load testing.",
          "risk", "request|load|server|million|concurren", "load|test|capacity|risk|limit|server|million")),
    (Case("thanks", "تمام شكرا يا جماعة. Thank you, everyone.", "none", "", ""),
     Case("pause", "ناخد بريك. Let's pause for coffee.", "none", "", "")),
    (Case("label", "The button label is Settings.", "none", "", ""),
     Case("agenda", "Next on the agenda is the demo.", "none", "", "")),
]


def grade(case, rows, line):
    if case.kind == "none":
        return not rows
    if len(rows) != 1:
        return False
    row, = rows
    ref = row.get("ref") or {}
    return bool(row["kind"] == case.kind and row["lines"] == [line] and row["quote"] == case.spoken
                and re.search(case.subject, row["text"], re.I) and re.search(case.signal, row["text"], re.I)
                and (ref.get("uid") == case.name if case.record else not ref))


def trial(pair):
    memory = [dict(uid=c.name, text=c.record, status="active", changes=[]) for c in pair if c.kind == "conflict"]
    questions = [dict(uid=c.name, text=c.record, meeting="Planning", date="2026-01-02")
                 for c in pair if c.kind == "reminder"]
    service = LiveSessions(Session(), predict, lambda *_: memory, lambda *_: questions)
    transcript = "\n".join(f"{speaker}: {c.spoken}" for speaker, c in zip(("Ali", "Hana"), pair, strict=True))
    start = time.monotonic()
    rows = service.assist(CTX, "s", transcript)["suggestions"]
    elapsed = round(1000 * (time.monotonic() - start))
    passed = [grade(c, [r for r in rows if n in r["lines"]], n) for n, c in enumerate(pair, 1)]
    if any(len(r["lines"]) != 1 or r["lines"][0] not in (1, 2) for r in rows):
        passed = [False, False]
    report(engineering=[c.name for c in pair], passed=passed, elapsed=elapsed,
           actual=[(r["kind"], r["lines"], (r.get("ref") or {}).get("uid")) for r in rows])
    return passed


if __name__ == "__main__":
    os.environ.update(MEETING_SESSION_PROVIDER="ollama", MEETING_EXTRACT_PROVIDER="ollama")
    checks = [ok for reverse in (False, True) for pair in PAIRS
              for ok in trial(pair[::-1] if reverse else pair)]
    report(engineeringScore=sum(checks), total=len(checks))
    sys.exit(0 if all(checks) else 1)
