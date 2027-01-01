"""Server-issued evidence for a single host and room. No legacy shared grants."""
import logging
import re
from collections.abc import Callable

from types import SimpleNamespace

from pydantic import BaseModel, ConfigDict, Field, SecretStr
from pydantic.alias_generators import to_camel

from syntrace_ai import lifecycle
from syntrace_ai.graph.query_engine import AccessContext, knowledge_scopes, run_query
from syntrace_ai.meetings.errors import MeetingError
from syntrace_ai.meetings.text import mask_sensitive

log = logging.getLogger(__name__)


class LiveEvidenceScope(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, extra="forbid", strict=True)
    company_id: str = Field(min_length=1, max_length=200)
    employee_id: str = Field(min_length=1, max_length=200)
    project_id: str = Field(min_length=1, max_length=100)
    scope_id: str = Field(pattern=r"^[A-F0-9]{64}$")
    jira_key: str | None = Field(default=None, pattern=r"^[A-Z][A-Z0-9_]{0,99}$")
    binding_ids: list[str] = Field(default_factory=list, max_length=5000)
    activity: bool = False
    code: bool = False
    documentation: bool = False
    requirements: bool = False
    meeting_notes: bool = False
    meeting_history: bool = False
    traceability_grant: SecretStr | None = Field(default=None, exclude=True, repr=False)
    authorization_revision: str | None = Field(default=None, pattern=r"^[A-Fa-f0-9]{64}$")
    trace_permissions: list[str] | None = None

    def context(self):
        project = (self.project_id,)
        jira = (self.jira_key,) if self.jira_key else ()
        return AccessContext(
            self.company_id, jira, employee_id=self.employee_id, authorization_revision=self.scope_id,
            jira_projects=jira, github_jira_project_bindings=(),
            documentation_projects=project if self.documentation else (),
            requirements_projects=project if self.requirements else (),
            meeting_knowledge_projects=project if self.meeting_notes else (),
            meeting_projects=project if self.meeting_history else (), can_read_meetings=self.meeting_history,
            github_projects=project if self.activity or self.code else (),
            allowed_github_binding_ids=tuple(b for b in self.binding_ids if b.strip()),
            can_read_github_activity=self.activity, can_read_github_code=self.code)


def _read(source: str, fetch: Callable):
    try:
        return fetch()
    except lifecycle.Inactive:
        raise
    except Exception as exc:
        log.warning("live %s unavailable: %s", source, type(exc).__name__)
        return []


def facts(ctx, text):
    from syntrace_ai.graph.semantic_search import semantic_search
    from syntrace_ai.graph.embeddings import embed_texts
    from syntrace_ai.github import github_graph
    from syntrace_ai.meetings.meeting_notes import LIVE_FACT_MIN_SCORE
    from syntrace_ai.workers.knowledge_worker import search_knowledge

    text = text[-3000:]
    result = []
    if ctx.jira_projects:
        for hit in _read("jira", lambda: semantic_search(text, ctx, min_score=LIVE_FACT_MIN_SCORE))[:3]:
            key = hit.get("key") or ""
            if (not hit.get("restricted") and not hit.get("incomplete") and
                    re.fullmatch(re.escape(ctx.jira_projects[0]) + r"-[0-9]+", key)):
                result.append(dict(type="ticket", key=key, text=hit.get("summary"), status=hit.get("status")))
    scopes = knowledge_scopes(ctx)
    if any(scopes.values()):
        for hit in _read("knowledge", lambda: search_knowledge(text, ctx, k=3)):
            kind = hit.get("source_kind")
            if hit.get("project_id") in scopes.get(kind, ()) and hit.get("evidence_id") and hit.get("source_id"):
                result.append(dict(type=kind, key=f'{hit["source_id"]}:{hit["evidence_id"]}',
                                   where=f'{kind}: {hit.get("title") or hit["source_id"]}',
                                   text=hit.get("text") or hit.get("quote")))
    if ctx.github_projects and ctx.allowed_github_binding_ids:
        for hit in _read("github", lambda: github_graph.search_code(text, ctx, run_query, embed_texts, k=2)):
            kind = hit.get("kind")
            if kind == "code" and ctx.can_read_github_code:
                label = f'{hit.get("path")}:{hit.get("start_line")}'
            elif kind in ("pull_request", "commit") and ctx.can_read_github_activity:
                label = f'PR #{hit.get("number")}' if kind == "pull_request" else hit.get("sha")
            else:
                continue
            result.append(dict(type=kind, key=hit.get("uid") or hit.get("url") or label,
                               where=f"GitHub {label}", text=hit.get("title") or hit.get("text")))
    for row in result:
        for field in ("text", "where", "status"):
            if row.get(field):
                row[field] = mask_sensitive(row[field][:500])
    return [row for row in result if row.get("text") and row.get("key") and len(row["key"]) <= 1024]


def trace(scope, text):
    """Resolve one named requirement against the host's current, pinned SQL read."""
    from syntrace_ai.assistant import traceability_client, traceability_report

    if not (scope.requirements and scope.traceability_grant and scope.authorization_revision
            and scope.trace_permissions):
        return []
    terms = re.findall(r"(?:\brequirement|\btrace|متطلب|تتبع)\s*[:：]\s*([^\n;؛?؟]{1,200})(?=[\n;؛?؟]|$)",
                       text, re.I)
    if len(terms) != 1:
        return []
    auth = SimpleNamespace(contract_version=1, authorization_revision=scope.authorization_revision,
                           effective_permissions=scope.trace_permissions,
                           source_scopes=SimpleNamespace(requirements_project_ids=[scope.project_id]))
    envelope = SimpleNamespace(company_id=scope.company_id, employee_id=scope.employee_id,
                               feature_authorization=auth, traceability_grant=scope.traceability_grant)
    result = traceability_client.lookup(envelope, terms[0], project=scope.project_id)
    if result.status != "verified":
        return []
    item = result.evaluation
    cite = item["citation"]
    if cite["projectId"] != scope.project_id:
        return []
    report, _ = traceability_report.render(item, SimpleNamespace(arabic=False, topics=()))
    return [dict(type="traceability", key=cite["requirementId"],
                 where=f"Requirement {cite['requirementId']} v{cite['sourceVersion']}",
                 text=mask_sensitive(report[:2500]), status="SQL evidence")]


def bind(live, tx, state, request, scope):
    if scope and (state.get("started_by") != scope.employee_id or state["tenant_id"] != scope.company_id
                  or state.get("wire_project") != scope.project_id or request.allowed_projects != [scope.project_id]):
        raise MeetingError("invalid room evidence scope", 403)
    if not scope or not scope.meeting_history:
        live.history = live.open_questions = lambda *_: []
    live.facts = None
    if scope:
        context = scope.context()
        live.facts = lambda _, text, project: (
            _read("traceability", lambda: trace(scope, text)) + facts(context, text))
    scope_id = scope.scope_id if scope else ""
    if state.get("evidence_scope_id") != scope_id:
        # An earlier suggestion can itself contain protected material. Rotate the
        # entire cache under the session lock, keeping the transcript cursor.
        tx.run("""MATCH (s:LiveSession {uid:$uid, tenant_id:$tenant})
                  SET s.evidence_scope_id=$scope, s.keys=[], s.suggestions=[], s.dismissed=[], s.resolutions=[]""",
               uid=state["uid"], tenant=state["tenant_id"], scope=scope_id).consume()
