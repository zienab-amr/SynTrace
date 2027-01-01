"""Poll the real .NET finalizer and read its new, unapproved AI source. No raw model output."""
import json
import re
import sys
import time
from pathlib import Path

import httpx


def report(**fields):
    print("LAB", json.dumps(fields, separators=(",", ":")), flush=True)


def has(text, *patterns):
    return all(re.search(p, text or "", re.I) is not None for p in patterns)


LOGOUT = r"\blog(?:s|ged|ging)?(?:[ -]+(?:the )?users? )?[ -]?out\b|تسجيل الخروج"


def topics(s):
    return [int(has(s, p)) for p in (r"pdf|بي دي إف", r"invoic|فاتور|فواتير", r"test|اختبار|تست",
                                    "nora|norah|نورا|نورة", "friday|الجمعة", LOGOUT,
                                    r"stag|بيئة الاختبار", "csv|سي إس في", "scope|excluded|خارج")]


def normalized(s):
    return "".join(ch.lower() for ch in s if ch.isalnum())


def supported(item, rows):
    lines = item.get("evidenceLines") or []
    if not lines or any(number not in rows for number in lines):
        return False
    body = normalized(" ".join(rows[n] for n in lines))
    parts = [normalized(v) for v in re.split(r"…|\.\.\.", item.get("evidence") or "")]
    start = 0
    for part in parts:
        pos = body.find(part, start)
        if pos < 0:
            return False
        start = pos + len(part)
    return bool(any(parts))


def evaluate(result, rows):
    status = result["status"]
    summary = result.get("summary")
    items = result.get("items", [])
    report(pending=status == "pending_review", failed=status == "failed",
           analysisError=bool(result.get("analysisError")), rejected=result["rejectedItems"],
           summary=bool(summary), summaryTopics=topics(summary), items=len(items),
           excludedCSV=any(has(i["text"], "csv") and i["id"] in result["scope"]["outOfScope"] for i in items))
    actions = [i for i in items if i["type"] == "action_item"]
    requirements = [i for i in items if i["type"] == "requirement"]
    excluded = set(result["scope"]["outOfScope"])
    pdf = [i for i in requirements if has(i["text"], "invoic", "pdf", "download")
           and i["id"] in result["scope"]["agreed"] and has(i["speaker"], "nora")]
    drafts_all = [d for i in items for d in i["drafts"]]
    info = result.get("runInfo") or {}
    report(indexedEvidence=bool((info.get("prompts") or {}).get("live_extract")))
    counts = info.get("rejection_counts") or {}
    report(reasons={k: counts[k] for k in ("type", "empty", "contact", "evidence", "judgement", "commitment", "other")
                    if type(counts.get(k)) is int})
    metrics = dict(exactQuotes=sum(supported(i, rows) for i in items),
           tasks=len(actions), requirements=len(requirements),
           pdfRequirement=bool(pdf),
           excludedCSV=any(has(i["text"], "csv") and i["id"] in excluded
                           and has(i["speaker"], "nora") and not i["drafts"] for i in items),
           pdfTestAssigned=any(has(i["text"], "test", "pdf") and has(i["owner"], "nora") and has(i["speaker"], "nora")
                               and has(i["due"], "friday") for i in actions),
           logoutFix=any(has(i["text"], LOGOUT, "fix|resolv|correct|address")
                         and has(i["speaker"], "omar") for i in actions),
           stagingTask=any(has(i["text"], "stag", "push|deploy") and has(i["speaker"], "omar") for i in actions),
           csvTask=any(has(i["text"], "csv") for i in actions),
           csvDraft=any(has(d["title"], "csv") for d in drafts_all),
           pdfDraft=any(has(d["title"], "pdf", "invoic") for i in pdf for d in i["drafts"]),
           published=sum(bool(d["jiraKey"]) for d in drafts_all))
    passed = meets_expectations(metrics, topics(summary), len(items))
    report(stage="quality", qualityPassed=passed, **metrics)
    for i in items:
        category = i["type"]
        drafts = i.get("drafts", [])
        report(kind=category if category in {"requirement", "action_item", "decision", "blocker", "open_question"} else "other",
               topics=topics(i["text"]), agreed=i["id"] in result["scope"]["agreed"],
               openScope=i["id"] in result["scope"].get("open", []),
               clear=i.get("clarity") == "clear", draftableRelation=i.get("relation") in ("new", "change"),
               download=has(i["text"], "download"), agreementWords=has(i.get("evidence"), "agreed|decided|اتفقنا|قررنا"),
               excluded=i["id"] in result["scope"]["outOfScope"], quote=supported(i, rows), lines=len(i["evidenceLines"]),
               speaker=[int(has(i["speaker"], n)) for n in ("Mona", "Nora", "Omar", "Sam")],
               ownerNora=has(i["owner"], "nora|نورا|نورة"), dueFriday=has(i["due"], "friday|الجمعة"),
               needsReview=i["needsReview"], story=bool(i["userStory"]), drafts=len(drafts))
        for d in drafts:
            report(draftTopics=topics(d["title"]), subtasks=len(d["subtasks"]), acceptance=len(d["acceptance"]),
                   published=bool(d.get("jiraKey")))
    return passed and status == "pending_review" and not result.get("analysisError")


def meets_expectations(metrics, summary_topics, count):
    """Only the public lab scenario has this rubric. Never change product data to fit it."""
    return (metrics["tasks"] == 3 and metrics["exactQuotes"] == count
            and all(metrics[name] for name in ("pdfRequirement", "pdfTestAssigned", "logoutFix",
                                                "stagingTask", "pdfDraft", "excludedCSV"))
            and not any(metrics[name] for name in ("csvTask", "csvDraft", "published"))
            and all(summary_topics[i] for i in (0, 1, 5, 6)))


def main(folder):
    mid = (folder / "id").read_text()
    secret = (folder / "internal").read_text()
    failures = 0
    with httpx.Client(headers={"X-Internal-Api-Key": secret}, trust_env=False, timeout=180) as c:
        for turn in range(120):
            state = c.post("http://127.0.0.1:18993/fixture/process/" + mid).raise_for_status().json()
            source = state["analysisSourceId"]
            if turn % 6 == 0 or state["status"] in ("Failed", "Completed"):
                report(stage="finalizer", elapsedPolls=turn, source=bool(source), error=state["error"],
                       completed=state["status"] == "Completed", incomplete=state["captureIncomplete"])
            failures = failures + 1 if state["error"] else 0
            if source and (state["status"] in ("Failed", "Completed") or failures >= 2):
                view = c.get("http://127.0.0.1:18000/meetings/" + source,
                             params=dict(companyId=state["company"], allowedProjects=state["project"]))
                if failures >= 2 and view.is_success and view.json().get("status") == "processing" and failures < 3:
                    time.sleep(10)
                    continue
                rows = c.get("http://127.0.0.1:18993/fixture/segments/" + mid).raise_for_status().json()
                ok = evaluate(view.raise_for_status().json(), {s["sequenceNumber"]: s["text"] for s in rows})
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
