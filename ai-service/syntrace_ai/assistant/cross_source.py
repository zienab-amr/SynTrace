"""Scoped fast paths for questions whose evidence chain is known in advance."""
import re

from syntrace_ai.assistant import timing
from syntrace_ai.github import github_graph
from syntrace_ai.graph import query_engine as graph
from syntrace_ai.meetings.meeting_notes import meeting_ctx


_DELIVERY = re.compile(
    r"(?:did|have|were) (?:the )?(?:last|latest) meeting requirements "
    r"(?:been )?(?:ship(?:ped)?|deployed|released)", re.I,
)
_IMPLEMENTATION = re.compile(
    r"(?:(?:el|al) )?requirements (?:bta3et|beta3et|bta3t) (?:akher|a5er|akhr) "
    r"meeting (?:etnafazet|etnafzet|etnafezet)(?: wala (?:la2?|lesa))?|"
    r"(?:has code been written for|have we implemented) (?:the )?requirements "
    r"(?:agreed|discussed) (?:in|at) (?:(?:the|its) )?(?:last|latest) meeting"
    r"|المتطلبات اللي اتفقنا عليها في (?:آخر|اخر) (?:اجتماع|ميتنج)[،,]? اتكتب لها كود(?: ولا لسه)?"
    r"|(?:هل )?اتكتب كود للمتطلبات اللي اتفقنا عليها في (?:آخر|اخر) (?:اجتماع|ميتنج)",
    re.I,
)
_ACTIONS = re.compile(
    r"(?:what were|list|show) (?:the )?action items from (?:the|its) (?:last|latest) meeting"
    r",? and were they turned into tickets and finished"
    r"|إيه الـ action items من آخر اجتماع، واتعملها تذاكر واتخلصت ولا لأ", re.I,
)
_PROJECT = r"(?:jira\s+project|project|مشروع)\s+([\w-]+)"
_PREFIX = re.compile(r"^(?:for\s+|in\s+|في\s+|ل)?" + _PROJECT + r"\s*[,،:]\s*", re.I)
_SUFFIX = re.compile(r"\s+(?:for\s+|in\s+|في\s+|ل)" + _PROJECT + r"$", re.I)
_HINT = re.compile(r"\s*\((?:meetings?|jira|github|knowledge)(?:\s*\+\s*(?:meetings?|jira|github|knowledge))*\)[ .!?؟]*$", re.I)


def _result(text, source="graph_query"):
    return {"status": "ok", "source": source, "answer": text, "links": []}


def _latest_items(project, ctx, item_type):
    # Select the latest source before filtering approvals. Never expose an
    # unapproved title or silently substitute an older meeting.
    return graph.run_query("""
        MATCH (s:Source {tenant_id:$tenant, project_key:$project})
        WITH s ORDER BY coalesce(s.meeting_date, '') DESC, s.created_at DESC, s.uid LIMIT 1
        WITH s WHERE s.status = 'approved'
        OPTIONAL MATCH (s)-[:HAS_ITEM]->(i:MeetingItem {status:'approved', type:$item_type})
        OPTIONAL MATCH (i)-[:MENTIONS]->(w:WorkItem {tenant_id:$tenant, project_key:$project})
        WHERE w.project_key IN $jira
        OPTIONAL MATCH (i)-[:HAS_DRAFT]->(:DraftTask)-[:PUBLISHED_AS]->(d:WorkItem {tenant_id:$tenant, project_key:$project})
        WHERE d.project_key IN $jira
        RETURN s.title AS title, i.uid AS item, i.text AS requirement,
               collect(DISTINCT w {.key, .key_aliases, .status, .statusCategory}) AS mentioned,
               collect(DISTINCT d {.key, .key_aliases, .status, .statusCategory}) AS published
        ORDER BY item LIMIT 31
    """,
        tenant=ctx.tenant_id, project=project, jira=list(ctx.allowed_projects), item_type=item_type)


def _actions(project, ctx, ar):
    rows = _latest_items(project, ctx, "action_item")
    if not rows or not rows[0]["item"]:
        return _result(f"مفيش بنود عمل معتمدة متاحة من آخر اجتماع في {project}." if ar else
                       f"No approved action items from the latest meeting are available in {project}.")
    lines = [f"{project} — {rows[0]['title'] or project}"]
    for row in rows[:30]:
        published = {w["key"] for w in row["published"] if w and w.get("key")}
        tickets = {w["key"]: w for w in row["mentioned"] + row["published"] if w and w.get("key")}
        details = []
        for key, ticket in sorted(tickets.items()):
            relation = ("اتنشأت من المسودة" if ar else "created from draft") if key in published else (
                "مرتبطة بالبند" if ar else "linked to item")
            category = ticket.get("statusCategory")
            if category == "done":
                state = "مكتملة" if ar else "finished"
            elif category in ("new", "indeterminate"):
                state = "لسه مخلصتش" if ar else "unfinished"
            else:
                state = "الاكتمال غير مؤكد" if ar else "completion unknown"
            details.append(f"{key} ({relation}, {state})")
        detail = "; ".join(details) or ("مفيش تذكرة مرتبطة ظاهرة" if ar else "no visible linked Jira ticket")
        lines.append(f"- {row['requirement']} — {detail}")
    if len(rows) > 30:
        lines.append("تم عرض أول 30 بند." if ar else "Showing the first 30 action items.")
    return _result("\n".join(lines))


def _implementation(project, ctx, ar):
    rows = [dict(row, tickets=row["mentioned"] + row["published"]) for row in _latest_items(project, ctx, "requirement")]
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
        # An ambiguous current/historical key must never be attributed by iteration order.
        owners = {}
        for key, w in tickets.items():
            for alias in [key, *(w.get("key_aliases") or [])]:
                if alias:
                    owners.setdefault(alias, set()).add(key)
        aliases = {alias: next(iter(keys)) for alias, keys in owners.items() if len(keys) == 1}
        # Batch all linked ticket keys into one lookup per activity type.
        for label, field in (("Commit", "left(n.sha, 7)"), ("PullRequest", "toString(n.number)")):
            matches = graph.run_query(f"""
                MATCH (n:{label} {{tenant_id:$tenant}})-[:IN_REPO]->(r:GitHubRepository {{tenant_id:$tenant}})
                WHERE n.syntrace_project_id IN $projects AND n.binding_id IN $bindings
                  AND r.syntrace_project_id=n.syntrace_project_id AND r.binding_id=n.binding_id
                  AND ($pairs IS NULL OR any(p IN $pairs WHERE p.project=n.syntrace_project_id AND p.binding=n.binding_id))
                UNWIND n.jira_keys AS k WITH n, r, k WHERE k IN $keys
                // Also reject collisions with tickets outside the returned meeting items,
                // within the same authorized Jira project. Count nodes, not nullable uid properties.
                CALL {{
                    WITH k
                    MATCH (candidate:WorkItem {{tenant_id:$tenant, project_key:$jira_project}})
                    WHERE candidate.key = k OR k IN coalesce(candidate.key_aliases, [])
                    RETURN count(DISTINCT candidate) AS owner_count
                }}
                WITH n, r, k WHERE owner_count = 1
                RETURN k, r.full_name AS repo, min({field}) AS example
                ORDER BY repo, k
            """, tenant=ctx.tenant_id, keys=list(aliases), projects=github_graph._projects(ctx),
                bindings=list(ctx.allowed_github_binding_ids), pairs=pairs, jira_project=project)
            for match in matches:
                example = match["example"]
                if example and match["k"] in aliases:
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
    intent, _ = meeting_intent(question)
    if intent == "delivery":
        return "Which project do you mean? Confirming a release also requires deployment evidence."
    if intent == "actions":
        return ("تقصدي بنود العمل من آخر اجتماع في أنهي مشروع؟" if re.search("[\u0600-\u06ff]", question) else
                "Which project should I check for action items from the latest meeting?")
    if re.search("[\u0600-\u06ff]", question):
        return "تقصدي آخر اجتماع في أنهي مشروع عشان أراجع تنفيذ المتطلبات؟"
    return "Which project's last meeting requirements should I check for implementation?"


def meeting_intent(question):
    text = _HINT.sub("", " ".join(question.split())).strip(" .!?؟")
    named = _PREFIX.search(text) or _SUFFIX.search(text)
    body = (text[:named.start()] + text[named.end():]).strip(" .!?؟") if named else text
    project = named[1] if named else None
    if _DELIVERY.fullmatch(body):
        return "delivery", project
    if _IMPLEMENTATION.fullmatch(body):
        return "implementation", project
    if _ACTIONS.fullmatch(body):
        return "actions", project
    return None, project


def implementation_intent(question):
    intent, project = meeting_intent(question)
    return intent == "implementation", project


def answer(question, ctx):
    body = _HINT.sub("", question)
    ar = bool(re.search("[\u0600-\u06ff]", body))
    intent, named = meeting_intent(question)
    # Other comparisons require at least one readable source on each side.
    # When evidence exists keep the exploratory path and its grounding checks.
    doc = re.search(r"uploaded requirements document|what does the document say|ملف الـ requirements|الـ document بيقول", body, re.I)
    meeting = re.search(r"action items from the last meeting|requirement change in meetings|pull requests since the last meeting|dark mode the client proposed|action items من آخر اجتماع|متطلب اتغير في الاجتماعات|PRs اللي اتعملت بعد آخر اجتماع|dark mode اللي العميل اقترحه", body, re.I)
    if not (intent or doc or meeting):
        return None
    scopes = graph.knowledge_scopes(ctx)
    projects = tuple(meeting_ctx(ctx).allowed_projects) if ctx.can_read_meetings else ()
    with timing.stage("cross_source_evidence"):
        if intent:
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
            if intent == "delivery":
                return _result(f"I cannot confirm a release for {project} from meeting notes or code activity alone. "
                               "Deployment records are needed. I can check linked implementation evidence instead.")
            if intent == "actions":
                return _actions(project, ctx, ar)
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
