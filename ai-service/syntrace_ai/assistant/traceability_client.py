"""Read-only capability relay. No model, graph, memory, or cache dependencies."""
from dataclasses import dataclass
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


def _valid_envelope(data, body):
    if not isinstance(data, dict) or data.get("contractVersion") != 1 or data.get("source") != "authoritativeSql":
        return False
    for key in ("companyId", "employeeId", "projectId", "operation", "view"):
        if data.get(key) != body[key]:
            return False
    if not _REVISION.fullmatch(str(data.get("readRevision", ""))):
        return False
    return isinstance(data.get("result"), dict)


def _confirmed(data, body):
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


class _Conflict(Exception):
    pass


class _Unavailable(Exception):
    pass


def _scope(request):
    auth = request.feature_authorization
    grant = request.traceability_grant
    if (not grant or not auth or auth.contract_version != 1
            or not _PERMISSIONS.issubset(auth.effective_permissions)
            or not _REVISION.fullmatch(auth.authorization_revision)):
        raise _Unavailable
    projects = set(auth.source_scopes.requirements_project_ids)
    if not projects or len(projects) > 1000:
        raise _Unavailable
    return projects


def _read(request, project, **fields):
    if project not in _scope(request) or not project.strip() or len(project) > 450:
        raise _Unavailable
    origin = os.getenv("KNOWLEDGE_API_URL", "").rstrip("/")
    key = os.getenv("AI_API_KEY")
    if not key or not _ORIGIN.fullmatch(origin):
        raise _Unavailable
    body = dict(**fields, companyId=request.company_id, employeeId=request.employee_id,
                projectId=project, authorizationRevision=request.feature_authorization.authorization_revision)
    try:
        with requests.Session() as session:
            session.trust_env = False
            response = session.post(
                origin + "/api/internal/traceability/assistant/read", json=body,
                headers={"X-Internal-Api-Key": key, "X-Traceability-Grant": request.traceability_grant.get_secret_value()},
                allow_redirects=False, timeout=(2, 5))
            if response.status_code == 409:
                raise _Conflict
            if response.status_code != 200:
                raise _Unavailable
            data = response.json()
    except (requests.RequestException, ValueError, RecursionError):
        raise _Unavailable from None
    if not _valid_envelope(data, body):
        raise _Unavailable
    if "expectedReadRevision" in body and data["readRevision"] != body["expectedReadRevision"]:
        raise _Unavailable
    return data


def approved(request, requirement_id: UUID) -> bool:
    try:
        projects = _scope(request)
        if len(projects) != 1 or not requirement_id.int:
            return False
        project = projects.pop()
        data = _read(request, project, operation="search", view="all",
                     requirementId=str(requirement_id), offset=0, limit=1)
        return _confirmed(data, dict(projectId=project, requirementId=str(requirement_id)))
    except (_Conflict, _Unavailable):
        return False


@dataclass(frozen=True)
class Lookup:
    status: str
    items: tuple = ()
    evaluation: dict | None = None


def _identity(item, project):
    if not isinstance(item, dict) or not isinstance(item.get("requirement"), str):
        raise _Unavailable
    c = item.get("citation")
    if (not isinstance(c, dict) or c.get("sourceType") != "requirement"
            or c.get("projectId") != project or not c.get("approvedAtUtc")
            or type(c.get("sourceVersion")) is not int or not item["requirement"].strip()):
        raise _Unavailable
    for key in ("requirementId", "evidenceId"):
        value = c.get(key)
        if not isinstance(value, str) or not re.fullmatch(_ID, value) or not UUID(value).int:
            raise _Unavailable
    return c["requirementId"], c["evidenceId"], c["sourceVersion"]


def _lookup(request, project, term, view):
    # At most two pages of two choices. Never infer uniqueness from a truncated page.
    by_id = bool(re.fullmatch(_ID, term, re.I))
    filters = {"requirementId": term.lower()} if by_id else {"search": term}
    items, seen = [], set()
    for page in range(2):
        offset = page * 2
        data = _read(request, project, operation="search", view="all", offset=offset, limit=2, **filters)
        result = data["result"]
        rows, count = result.get("items"), result.get("total")
        if (type(count) is not int or count < offset or not isinstance(rows, list)
                or result.get("offset") != offset or result.get("limit") != 2
                or len(rows) != min(2, count-offset) or (page and count != total)):
            raise _Unavailable
        total = count
        for row in rows:
            rid, _, _ = _identity(row, project)
            if rid in seen or (by_id and rid != term.lower()):
                raise _Unavailable
            seen.add(rid)
            items.append(row)
        filters["expectedReadRevision"] = data["readRevision"]
        if len(items) == total:
            if result.get("nextOffset") is not None:
                raise _Unavailable
            break
        if result.get("nextOffset") != len(items):
            raise _Unavailable
    if not items:
        return Lookup("empty")
    if total > 1:
        return Lookup("ambiguous", tuple(items))
    identity = _identity(items[0], project)
    data = _read(request, project, operation="evaluate", view=view, offset=0, limit=10,
                 requirementId=identity[0], expectedEvidenceId=identity[1],
                 expectedReadRevision=filters["expectedReadRevision"])
    result = data["result"]
    if _identity(result, project) != identity or result["requirement"] != items[0]["requirement"]:
        raise _Unavailable
    sections = ("coverage", "impact", "delivery", "evidence") if view == "all" else (view,)
    if any(not isinstance(result.get(section), dict) for section in sections):
        raise _Unavailable
    return Lookup("verified", evaluation=result)


def lookup(request, term, *, project=None, view="all"):
    term = term.strip()
    if not term or len(term) > 200 or view not in ("all", "coverage", "impact", "delivery", "evidence"):
        return Lookup("invalid")
    for attempt in range(2):
        try:
            projects = _scope(request)
            if project is None:
                if len(projects) != 1:
                    return Lookup("projects", tuple(sorted(projects)[:4]))
                project = projects.pop()
            return _lookup(request, project, term, view)
        except _Conflict:
            if attempt:
                return Lookup("changed")
        except _Unavailable:
            return Lookup("unavailable")
