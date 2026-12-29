"""Poll the real .NET finalizer and read its new, unapproved AI source. No raw model output."""
import json
import os
import re
import sys
import time
from pathlib import Path

import httpx


def report(**fields):
    print("LAB", json.dumps(fields, separators=(",", ":")), flush=True)


def has(text, *patterns):
    return all(re.search(p, text or "", re.I) is not None for p in patterns)


def topics(s):
    return [int(has(s, p)) for p in (r"pdf|بي دي إف", r"invoic|فاتور|فواتير", r"test|اختبار|تست",
                                    "nora|norah|نورا|نورة", "friday|الجمعة", r"log\s?out|تسجيل الخروج",
                                    r"stag|بيئة الاختبار", "csv|سي إس في", "scope|excluded|خارج")]


def evaluate(result):
    status = result["status"]
    summary = result.get("summary")
    items = result.get("items", [])
    report(pending=status == "pending_review", failed=status == "failed",
           analysisError=bool(result.get("analysisError")), rejected=result["rejectedItems"],
           summary=bool(summary), summaryTopics=topics(summary), items=len(items),
           excludedCSV=any(has(i["text"], "csv") and i["id"] in result["scope"]["outOfScope"] for i in items))
    for i in items:
        category = i["type"]
        drafts = i.get("drafts", [])
        report(kind=category if category in {"requirement", "action_item", "decision", "blocker", "open_question"} else "other",
               topics=topics(i["text"]), agreed=i["id"] in result["scope"]["agreed"],
               excluded=i["id"] in result["scope"]["outOfScope"], quote=bool(i["evidence"]), lines=len(i["evidenceLines"]),
               speaker=[int(has(i["speaker"], n)) for n in ("Mona", "Nora", "Omar", "Sam")],
               ownerNora=has(i["owner"], "nora|نورا|نورة"), dueFriday=has(i["due"], "friday|الجمعة"),
               needsReview=i["needsReview"], story=bool(i["userStory"]), drafts=len(drafts))
        for d in drafts:
            report(draftTopics=topics(d["title"]), subtasks=len(d["subtasks"]), acceptance=len(d["acceptance"]),
                   published=bool(d.get("jiraKey")))
    return status == "pending_review" and bool(items and summary) and not result.get("analysisError")


def main(folder):
    mid = (folder / "id").read_text()
    secret = (folder / "internal").read_text()
    with httpx.Client(headers={"X-Internal-Api-Key": secret}, trust_env=False, timeout=180) as c:
        for turn in range(120):
            state = c.post("http://127.0.0.1:18993/fixture/process/" + mid).raise_for_status().json()
            source = state["analysisSourceId"]
            if turn % 6 == 0 or state["status"] in ("Failed", "Completed"):
                report(stage="finalizer", elapsedPolls=turn, source=bool(source), error=state["error"],
                       completed=state["status"] == "Completed", incomplete=state["captureIncomplete"])
            if source and state["status"] in ("Failed", "Completed"):
                view = c.get("http://127.0.0.1:18000/meetings/" + source,
                             params=dict(companyId=state["company"], allowedProjects=state["project"]))
                ok = evaluate(view.raise_for_status().json())
                return ok and state["status"] == "Completed" and not state["captureIncomplete"]
            if not source and (turn >= 6 or state["status"] == "Failed"):
                return False
            time.sleep(10)
        return False


if __name__ == "__main__":
    try:
        sys.exit(0 if main(Path(sys.argv[1])) else 1)
    except Exception as e:
        report(failed=type(e).__name__, status=e.response.status_code if isinstance(e, httpx.HTTPStatusError) else 0)
        sys.exit(1)
