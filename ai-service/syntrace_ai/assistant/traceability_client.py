"""Read-only capability relay. No model, graph, memory, or cache dependencies."""
import os
import re
from uuid import UUID

import requests

_PERMISSIONS = {"Assistant.Use", "KnowledgeGraph.Read", "Requirements.ReadApproved"}
_REVISION = re.compile(r"[0-9a-fA-F]{64}")
_ORIGIN = re.compile(r"https?://(?:backend|localhost|127\.0\.0\.1|\[::1\])(?::[0-9]{1,5})?")
_ID = r"([a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})"
_APPROVAL = re.compile(r"(?:is requirement " + _ID + r" approved|هل المتطلب " + _ID + r" معتمد)[?؟]?", re.I)


def approval_id(request):
    """Only an explicit single-ID lookup. Never infer identity or scope from chat."""
    if request.transcript or request.added_to:
        return None
    match = _APPROVAL.fullmatch(request.question.strip())
    if match:
        return UUID(match.group(1) or match.group(2))
    return None


def _confirmed(data, body):
    if not isinstance(data, dict) or data.get("contractVersion") != 1 or data.get("source") != "authoritativeSql":
        return False
    for key in ("companyId", "employeeId", "projectId", "operation", "view"):
        if data.get(key) != body[key]:
            return False
    if not _REVISION.fullmatch(str(data.get("readRevision", ""))):
        return False
    result = data.get("result")
    if not isinstance(result, dict) or result.get("total") != 1:
        return False
    items = result.get("items")
    if not isinstance(items, list) or len(items) != 1 or not isinstance(items[0], dict):
        return False
    citation = items[0].get("citation")
    return (isinstance(citation, dict) and citation.get("sourceType") == "requirement"
            and citation.get("projectId") == body["projectId"]
            and citation.get("requirementId") == body["requirementId"]
            and bool(citation.get("approvedAtUtc")))


def approved(request, requirement_id: UUID) -> bool:
    """False means unverified, including inaccessible, stale and missing evidence."""
    auth = request.feature_authorization
    grant = request.traceability_grant
    if (not grant or not requirement_id.int or not auth or auth.contract_version != 1
            or not _PERMISSIONS.issubset(auth.effective_permissions)
            or not _REVISION.fullmatch(auth.authorization_revision)):
        return False
    projects = set(auth.source_scopes.requirements_project_ids)
    if len(projects) != 1:
        return False
    project = projects.pop()
    if not project.strip() or len(project) > 450:
        return False
    origin = os.getenv("KNOWLEDGE_API_URL", "").rstrip("/")
    key = os.getenv("AI_API_KEY")
    if not key or not _ORIGIN.fullmatch(origin):
        return False
    body = dict(companyId=request.company_id, employeeId=request.employee_id, projectId=project,
                authorizationRevision=auth.authorization_revision, operation="search",
                view="all", requirementId=str(requirement_id), offset=0, limit=1)
    try:
        with requests.Session() as session:
            session.trust_env = False
            response = session.post(
                origin + "/api/internal/traceability/assistant/read", json=body,
                headers={"X-Internal-Api-Key": key, "X-Traceability-Grant": grant.get_secret_value()},
                allow_redirects=False, timeout=(2, 5))
            return response.status_code == 200 and _confirmed(response.json(), body)
    except (requests.RequestException, ValueError, RecursionError):
        # HTTP exceptions may retain headers. Never log or propagate them.
        return False
