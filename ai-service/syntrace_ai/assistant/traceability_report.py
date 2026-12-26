"""Render only the authorized, pinned read. Never ask a model to infer evidence."""
import re


def _text(value, size=90):
    if not isinstance(value, str):
        return ""
    return re.sub(r"https?://\S+", "", " ".join(value.split()), flags=re.I)[:size]


def _map(value):
    return value if isinstance(value, dict) else {}


def _rows(group):
    rows = group.get("items")
    return [x for x in rows[:10] if isinstance(x, dict)] if isinstance(rows, list) else []


def _same(row, citation):
    return all(row.get(k) == citation[k] for k in ("evidenceId", "sourceVersion"))


def _github_link(row, group):
    kind = row.get("kind")
    path = {"commit": r"commit/[0-9a-fA-F]{7,64}", "pull_request": r"pull/[1-9]\d*",
            "file": r"blob/[^/?#\s]+/[^?#\s]+(?:#L\d+(?:-L\d+)?)?"}.get(kind)
    version = row.get("currentGitHubSourceVersion")
    allowed = group.get("readCode" if kind == "file" else "readActivity")
    if (allowed is not True or not path or not row.get("bindingId") or not row.get("entityId")
            or not isinstance(version, int) or version != row.get("confirmedGitHubSourceVersion")):
        return None
    url, repo = row.get("url"), row.get("repository")
    if not isinstance(repo, str) or not re.fullmatch(r"[\w.-]+/[\w.-]+", repo):
        return None
    if not isinstance(url, str) or not re.fullmatch("https://github[.]com/" + re.escape(repo) + "/" + path, url):
        return None
    if any(segment in (".", "..") for segment in url.split("/")) or "\\" in url:
        return None
    return dict(key=f"{kind} {_text(row.get('entityId'))}", url=url,
                source_type="github_" + kind, repository=repo, title=_text(row.get("label")) or repo)


def render(item, intent):
    ar = intent.arabic
    def say(en, arabic):
        return arabic if ar else en

    topics = set(intent.topics or ("coverage", "tests", "links", "defects", "delivery", "impact"))
    citation = item["citation"]
    coverage, evidence, impact = item["coverage"], item["evidence"], item["impact"]
    lines, links = [], []
    for section in (coverage, impact):
        if any(k in section and section[k] != citation[k] for k in ("requirementId","evidenceId","sourceVersion")):
            return say("Evidence versions disagree. Please retry.", "نسخ الأدلة مختلفة. جربي تاني."), []
    missing = say("unknown", "غير معروف")
    def count(group, key):
        n = group.get(key)
        if type(n) is not int or n < 0 or (group.get("state") == "partial" and n == 0):
            return missing
        return str(n)

    def visible(group):
        return group.get("state") in ("available", "partial")

    def current(group, state):
        return [r for r in _rows(group) if r.get("state") == state and _same(r, citation)]

    jira, gh = _map(coverage.get("jira")), _map(coverage.get("gitHub"))
    testing, bugs = _map(evidence.get("testing")), _map(evidence.get("defects"))
    work, code = _map(evidence.get("jira")), _map(evidence.get("github"))
    tests = _map(coverage.get("testing"))
    delivery = item["delivery"]
    failed = tests.get("reportedFailed")
    if type(failed) is int and failed > 0 and topics & {"tests","delivery","coverage"}:
        lines.append(say(f"{failed} current test(s) failed. Jira status alone cannot establish delivery.",
                         f"فيه فشل مسجّل في {failed} من الاختبارات الحالية. حالة Jira لوحدها مش دليل تسليم."))
    if "delivery" in topics:
        state = delivery.get("state")
        decision = _map(delivery.get("latestDecision"))
        blockers = delivery.get("blockers")
        if state == "acceptedByReviewer" and not (
                decision.get("decision") == "accepted" and _same(decision, citation) and blockers == []
                and not (type(failed) is int and failed > 0)):
            state = "needsReview"
        status = {
            "acceptedByReviewer": say("Accepted by a reviewer", "المراجع وافق على الإصدار الحالي"),
            "readyForReview": say("Ready for review, awaiting acceptance", "جاهز للمراجعة وفي انتظار القبول"),
            "withdrawn": say("Acceptance withdrawn", "تم سحب الموافقة"),
            "needsReview": say("Needs another review", "محتاج مراجعة جديدة"),
            "blocked": say("Delivery is blocked", "التسليم متوقف"),
        }.get(state, say("Delivery unverified", "التسليم غير مؤكد"))
        lines.append(status + say(". Production deployment is unverified.", ". النشر على الإنتاج غير مؤكد."))
        if isinstance(blockers, list) and blockers:
            reasons = {
                "jiraEvidenceUnavailable": say("Jira unavailable","أدلة Jira غير متاحة"),
                "noLinkedWorkItems": say("no linked work items","مفيش مهام مرتبطة"),
                "jiraItemsNotDoneOrUnknown": say("unfinished or unknown Jira status","حالة مهام Jira غير مكتملة أو غير معروفة"),
                "githubEvidenceNeedsReview": say("GitHub needs review","أدلة GitHub محتاجة مراجعة"),
                "noConfirmedCommitOrMergedPullRequest": say("missing implementation evidence","دليل التنفيذ ناقص"),
                "linkedPullRequestsNotMerged": say("unmerged PRs","طلبات دمج لسه مفتوحة"),
                "noCurrentTestCases": say("no current cases","مفيش اختبارات للإصدار الحالي"),
                "testsNotAllReportedPassed": say("not all tests have passed","نجاح كل الاختبارات لسه مش مؤكد"),
                "defectRetestRequired": say("retest required","محتاجين إعادة اختبار"),
                "defectEvidenceRequired": say("defect evidence missing","أدلة العيوب ناقصة"),
            }
            lines.append(say("Blockers — ", "أسباب التعطيل — ") +
                         ", ".join(reasons.get(_text(x), _text(x)) for x in blockers[:6]))

    if topics & {"coverage", "tests", "links", "delivery"}:
        refs = [f"{_text(r.get('issueKey'))} ({_text(r.get('status'))})"
                for r in current(work, "confirmed")[:4]] if visible(work) else []
        metric = f"Done {count(jira,'doneWorkItems')}/{count(jira,'linkedWorkItems')}" if visible(jira) else missing
        lines.append("Jira — " + " · ".join([metric] + refs))
    if topics & {"tests", "coverage", "delivery"}:
        if tests.get("currentCases") == 0:
            lines.append(say("No current test cases. No pass established.", "مفيش حالات اختبار للإصدار الحالي. النجاح غير مؤكد."))
        else:
            metrics = (("currentCases","cases","حالات"), ("executedCases","executed","اتنفذت"),
                       ("reportedPassed","passed","نجح"), ("reportedFailed","failed","فشل"),
                       ("blocked","blocked","متعطل"), ("notExecuted","not run","لم ينفذ"))
            lines.append(say("Manual reports, not CI — ", "نتائج مسجلة يدويًا، من غير إثبات CI — ") +
                         " · ".join(f"{say(en,arabic)} {count(tests,key)}" for key,en,arabic in metrics))
        for key, en, arabic in (("executionCoveragePercent","Execution coverage","تغطية التنفيذ"),
                                ("reportedPassCoveragePercent","Reported pass coverage","تغطية النجاح المسجّل")):
            percent = tests.get(key)
            if type(percent) in (int, float) and 0 <= percent <= 100:
                lines.append(f"{say(en,arabic)} {percent}%")
        for case in current(testing,"current")[:3]:
            run = _map(case.get("latestExecution"))
            outcome = missing
            if case.get("latestExecution") is None and "latestExecution" in case:
                outcome = say("no execution", "لم يُنفّذ")
            elif (case.get("testCaseId") and run.get("testCaseId") == case["testCaseId"]
                  and run.get("evidenceType") == "manualReported"):
                outcome = _text(run.get("outcome")) or missing
            lines.append(f"{_text(case.get('title')) or 'Test'} [{_text(case.get('testCaseId'))}] — {outcome}")
        if any(r.get("state") == "needsReview" for r in _rows(testing)):
            lines.append(say("Older test cases need review.", "حالات الإصدار السابق محتاجة مراجعة."))
    if topics & {"defects", "delivery", "coverage"}:
        rows = _rows(bugs) if visible(bugs) else []
        if not rows:
            total = count(bugs, "total") if visible(bugs) else missing
            lines.append(say("Visible defects — ", "العيوب الظاهرة — ") + total)
        for bug in rows[:5]:
            key = _text(bug.get("issueKey"))
            if bug.get("linkState") != "confirmed" or not _same(bug, citation):
                lines.append(key + say(" needs review", " محتاج مراجعة"))
                continue
            check = _text(bug.get("retestState")) or missing
            state = _text(bug.get("defectState")) or missing
            if ar:
                state = {"closedInJira":"مقفول في Jira", "open":"مفتوح"}.get(state,state)
                status = {"pending":"في الانتظار", "notLinked":"غير مرتبطة باختبار",
                          "reportedPassed":"نجاح مسجّل يدويًا", "reportedFailed":"فشل مسجّل يدويًا",
                          "blocked":"متعطلة"}.get(check,check)
            else:
                status = check
            lines.append(f"{key} — {state} · {say('retest','إعادة الاختبار')} {status}")
            if check != "reportedPassed":
                lines.append(say("A fix is unverified without a passing retest.", "الإصلاح غير مؤكد من غير إعادة اختبار ناجحة."))
    if topics & {"links", "coverage", "delivery"}:
        stats = []
        if visible(gh):
            for field, label, permission in (("confirmedCommits","commits","canReadActivity"),
                    ("confirmedPullRequests","PRs","canReadActivity"),("confirmedFiles","files","canReadCode")):
                if gh.get(permission) is True:
                    stats.append(f"{label} {count(gh,field)}")
        if visible(code):
            for row in current(code, "confirmed"):
                link = _github_link(row,code)
                if link and link not in links:
                    links.append(link)
        lines.append("GitHub — " + (" · ".join(stats) or (", ".join(x["key"] for x in links) or missing)))
        if any(r.get("state") == "needsReview" or not _same(r,citation) or
               r.get("confirmedGitHubSourceVersion") != r.get("currentGitHubSourceVersion") for r in _rows(code)) and visible(code):
            lines.append(say("Changed GitHub links need review.", "روابط GitHub المتغيرة محتاجة مراجعة."))
    groups = [gh, jira, work, code, bugs, testing]
    if "impact" in topics:
        change = _map(impact.get("change"))
        for key, en, arabic in (("textChanged","Requirement text changed","نص المتطلب اتغيّر"),
                                ("quoteChanged","Source quote changed","اقتباس المصدر اتغيّر")):
            if change.get(key) is True:
                lines.append(say(en,arabic))
        lines.append(say("Review candidates, not confirmed code changes", "عناصر للمراجعة، وتغيير الكود مش مؤكد"))
        for name, key in (("Jira","jira"),("GitHub","gitHub"),("Tests","testing")):
            group = _map(impact.get(key))
            groups.append(group)
            readable = key == "testing" or visible(group)
            refs = []
            for row in _rows(group)[:3] if readable else []:
                if key == "gitHub" and group.get("canReadCode" if row.get("kind")=="file" else "canReadActivity") is not True:
                    continue
                ref = _text(row.get("issueKey") or row.get("entityId") or row.get("testCaseId"))
                refs.append(ref + " " + _text(row.get("reason")))
            lines.append(f"{name} — " + (count(group,"total") if readable else missing) + " " + ", ".join(refs))
    if any(g.get("state") == "partial" or g.get("limited") or len(_rows(g)) > 3 for g in groups):
        lines.append(say("Partial results. Only visible evidence is shown.", "النتائج جزئية حسب الأدلة الظاهرة."))
    if any(g.get("state") in ("restricted","unavailable","notSynchronized") for g in groups):
        lines.append(say("Some sources are unavailable. Coverage is unknown for those sources.",
                         "بعض المصادر مش متاحة، وتغطيتها غير معروفة."))
    title = _text(citation.get("sourceTitle")) or say("Requirement", "متطلب")
    lines.append(f"{title} · v{citation['sourceVersion']} · {_text(item['requirement'],160)}\n"
                 f"ID {citation['requirementId']} · Evidence {citation['evidenceId']}")
    return "\n".join(lines), links
