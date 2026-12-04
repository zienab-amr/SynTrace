"""Scoped fast paths for questions whose evidence chain is known in advance."""
import re

from syntrace_ai.assistant import timing
from syntrace_ai.github import github_graph
from syntrace_ai.graph import query_engine as graph
from syntrace_ai.meetings.meeting_notes import meeting_ctx


_IMPLEMENTATION = re.compile(
    r"(?:has code been written for|have we implemented) (?:the )?requirements "
    r"(?:agreed|discussed) (?:in|at) (?:(?:the|its) )?(?:last|latest) meeting"
    r"|المتطلبات اللي اتفقنا عليها في (?:آخر|اخر) (?:اجتماع|ميتنج)[،,]? اتكتب لها كود(?: ولا لسه)?"
    r"|(?:هل )?اتكتب كود للمتطلبات اللي اتفقنا عليها في (?:آخر|اخر) (?:اجتماع|ميتنج)",
    re.I,
)
_PROJECT = r"(?:jira\s+project|project|مشروع)\s+([\w-]+)"
_PREFIX = re.compile(r"^(?:for\s+|in\s+|في\s+|ل)?" + _PROJECT + r"\s*[,،:]\s*", re.I)
_SUFFIX = re.compile(r"\s+(?:for\s+|in\s+|في\s+|ل)" + _PROJECT + r"$", re.I)
_HINT = re.compile(r"\s*\((?:meetings?|jira|github|knowledge)(?:\s*\+\s*(?:meetings?|jira|github|knowledge))*\)\s*$", re.I)


def _result(text, source="graph_query"):
    return {"status": "ok", "source": source, "answer": text, "links": []}


def _implementation(project, ctx, ar):
    # Select the latest source before filtering approvals. Never expose an
    # unapproved title or silently substitute an older meeting.
    rows = graph.run_query("""
        MATCH (s:Source {tenant_id:$tenant, project_key:$project})
        WITH s ORDER BY coalesce(s.meeting_date, '') DESC, s.created_at DESC, s.uid LIMIT 1
        WITH s WHERE s.status = 'approved'
        OPTIONAL MATCH (s)-[:HAS_ITEM]->(i:MeetingItem {status:'approved', type:'requirement'})
        OPTIONAL MATCH (i)-[:MENTIONS]->(w:WorkItem {tenant_id:$tenant, project_key:$project})
        WHERE w.project_key IN $jira
        OPTIONAL MATCH (i)-[:HAS_DRAFT]->(:DraftTask)-[:PUBLISHED_AS]->(d:WorkItem {tenant_id:$tenant, project_key:$project})
        WHERE d.project_key IN $jira
        RETURN s.title AS title, i.uid AS item, i.text AS requirement,
               collect(DISTINCT w {.key, .key_aliases}) + collect(DISTINCT d {.key, .key_aliases}) AS tickets
        ORDER BY item LIMIT 31
    """,
        tenant=ctx.tenant_id, project=project, jira=list(ctx.allowed_projects))
    if not rows or not rows[0]["item"]:
        return _result(f"مفيش متطلبات معتمدة متاحة من آخر اجتماع في مشروع {project} عشان أتحقق من تنفيذها."
                       if ar else f"No approved requirement items from the latest meeting source are available in {project} to verify implementation.")

    truncated = len(rows) > 30
    rows = rows[:30]
    tickets = {w["key"]: w for row in rows for w in row["tickets"] if w and w.get("key")}
    evidence = {}
    mappings = ctx.github_jira_project_bindings
    pairs = None if mappings is None else [{"binding": b, "project": p} for b, p, j in mappings if j == project]
    can_check = github_graph.available(ctx) and pairs != []
    if tickets and can_check:
        aliases = {alias: key for key, w in tickets.items() for alias in [key, *(w["key_aliases"] or [])]}
        # Batch all linked ticket keys into one lookup per activity type.
        for label, field in (("Commit", "left(n.sha, 7)"), ("PullRequest", "toString(n.number)")):
            matches = graph.run_query(f"""
                MATCH (n:{label} {{tenant_id:$tenant}})-[:IN_REPO]->(r:GitHubRepository {{tenant_id:$tenant}})
                WHERE n.syntrace_project_id IN $projects AND n.binding_id IN $bindings
                  AND r.syntrace_project_id=n.syntrace_project_id AND r.binding_id=n.binding_id
                  AND ($pairs IS NULL OR any(p IN $pairs WHERE p.project=n.syntrace_project_id AND p.binding=n.binding_id))
                UNWIND n.jira_keys AS k WITH n, r, k WHERE k IN $keys
                RETURN k, r.full_name AS repo, min({field}) AS example
                ORDER BY repo, k
            """, tenant=ctx.tenant_id, keys=list(aliases), projects=github_graph._projects(ctx),
                bindings=list(ctx.allowed_github_binding_ids), pairs=pairs)
            for match in matches:
                example = match["example"]
                if example:
                    name = "commit " if label == "Commit" else "PR #"
                    evidence.setdefault(aliases[match["k"]], []).append(f"{match['repo']} {name}{example}")

    lines = [f"{project} — {rows[0]['title'] or project}"]
    for row in rows:
        keys = sorted({w["key"] for w in row["tickets"] if w and w.get("key")})
        details = []
        for key in keys:
            missing = ("مفيش نشاط كود مرتبط ظاهر" if ar else "no visible linked code activity") if can_check else (
                "نشاط GitHub خارج النطاق المتاح" if ar else "GitHub activity is outside the available scope")
            details.append(f"{key}: " + (", ".join(dict.fromkeys(evidence.get(key, []))) or missing))
        text = "; ".join(details) or ("مفيش تذكرة مرتبطة ظاهرة" if ar else "no visible linked Jira ticket")
        lines.append(f"- {row['requirement']} — {text}")
    if truncated:
        lines.append("تم عرض أول 30 متطلب." if ar else "Showing the first 30 requirements.")
    return _result("\n".join(lines))


def project_prompt(question):
    if re.search("[\u0600-\u06ff]", question):
        return "تقصدي آخر اجتماع في أنهي مشروع عشان أراجع تنفيذ المتطلبات؟"
    return "Which project's last meeting requirements should I check for implementation?"


def implementation_intent(question):
    text = _HINT.sub("", " ".join(question.split())).strip(" .!?؟")
    named = _PREFIX.search(text) or _SUFFIX.search(text)
    body = (text[:named.start()] + text[named.end():]).strip(" .!?؟") if named else text
    return bool(_IMPLEMENTATION.fullmatch(body)), named[1] if named else None


def answer(question, ctx):
    body = _HINT.sub("", question)
    ar = bool(re.search("[\u0600-\u06ff]", body))
    implementation, named = implementation_intent(question)
    # Other comparisons require at least one readable source on each side.
    # When evidence exists keep the exploratory path and its grounding checks.
    doc = re.search(r"uploaded requirements document|what does the document say|ملف الـ requirements|الـ document بيقول", body, re.I)
    meeting = re.search(r"action items from the last meeting|requirement change in meetings|pull requests since the last meeting|dark mode the client proposed|action items من آخر اجتماع|متطلب اتغير في الاجتماعات|PRs اللي اتعملت بعد آخر اجتماع|dark mode اللي العميل اقترحه", body, re.I)
    if not (implementation or doc or meeting):
        return None
    scopes = graph.knowledge_scopes(ctx)
    projects = tuple(meeting_ctx(ctx).allowed_projects) if ctx.can_read_meetings else ()
    with timing.stage("cross_source_evidence"):
        if implementation:
            if named:
                project = next((p for p in projects if p.casefold() == named.casefold()), None)
            elif len(set(projects)) == 1:
                project = projects[0]
            elif projects:
                return _result(project_prompt(question), "clarification")
            else:
                project = None
            if not project:
                return _result("مفيش مشروع متاح لقراءة الاجتماع المطلوب." if ar else
                               "The requested meeting project is outside your available scope.")
            return _implementation(project, ctx, ar)
        if doc:
            found = graph.run_query("""
                MATCH (s:KnowledgeSource {tenant_id:$t})-[:HAS_EVIDENCE]->(:KnowledgeEvidence)
                WHERE (s.kind='Documentation' AND s.syntrace_project_id IN $docs)
                   OR (s.kind='Requirements' AND s.syntrace_project_id IN $reqs)
                RETURN 1 LIMIT 1
            """, t=ctx.tenant_id, docs=scopes["Documentation"], reqs=scopes["Requirements"])
            if not found:
                return _result("مفيش محتوى مستند معتمد متاح في نطاقك لإجراء المقارنة." if ar else
                               "No approved document evidence is available in your scope for this comparison.")
        if meeting:
            found = graph.run_query("""
                OPTIONAL MATCH (s:Source {tenant_id:$t, status:'approved'}) WHERE s.project_key IN $projects
                WITH s LIMIT 1
                OPTIONAL MATCH (k:KnowledgeSource {tenant_id:$t, kind:'MeetingNotes'}) WHERE k.syntrace_project_id IN $notes
                WITH s,k WHERE s IS NOT NULL OR k IS NOT NULL RETURN 1 LIMIT 1
            """, t=ctx.tenant_id, projects=list(projects), notes=scopes["MeetingNotes"])
            if not found:
                return _result("مفيش مصدر اجتماع معتمد متاح في نطاقك للتحقق من المقارنة." if ar else
                               "No approved meeting source is available in your scope to verify this comparison.")
    return None
