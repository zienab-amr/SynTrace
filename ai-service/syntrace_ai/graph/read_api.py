"""Bounded projection of the authorized Neo4j graph for the backend v1 gateway."""
from typing import Annotated, Literal
from pydantic import BaseModel, ConfigDict, Field, StringConstraints
from syntrace_ai.graph.query_engine import get_driver

Id = Annotated[str, StringConstraints(min_length=1, max_length=512, pattern=r"^[^\x00-\x1f\x7f]+$")]
Ids = Annotated[list[Id], Field(max_length=10000)]
Kind = Literal["project", "jira_project", "jira_issue", "jira_bug", "jira_sprint", "github_repository",
               "github_commit", "github_pull_request", "github_file", "documentation", "requirement", "meeting"]


class Scope(BaseModel):
    model_config = ConfigDict(strict=True, extra="forbid")
    companyId: Id
    employeeId: Id
    permissionRevision: Id
    selectedProjectId: Id | None = None
    projectIds: Ids
    jiraConnectionId: Id | None = None
    jiraCloudId: Id | None = None
    jiraProjectKeys: Ids
    gitHubActivityBindingIds: Ids
    gitHubCodeBindingIds: Ids
    documentationProjectIds: Ids
    requirementsProjectIds: Ids
    meetingProjectIds: Ids
    knowledgePublicationRevision: int = Field(ge=0)


class GraphRequest(BaseModel):
    model_config = ConfigDict(strict=True, extra="forbid")
    contractVersion: Literal[1]
    scopeRevision: Id
    scope: Scope
    search: str | None = Field(default=None, max_length=200)
    nodeType: Kind | None = None
    rootNodeId: Id | None = None
    limit: int = Field(ge=1, le=200)
    depth: int = Field(ge=1, le=2)


# All Cypher expressions below are constants. Only rows from these scoped projections
# may enter a root frontier, or take part in a label search or a limit.
JIRA = "n.jira_site_id = $cloud AND $connection IS NOT NULL"
PROJECT = "n.syntrace_project_id IN $projects"
GITHUB = PROJECT + " AND n.binding_id IN $bindings AND n.removed IS NULL"
REL = {"BELONGS_TO": "belongs_to", "IN_REPO": "belongs_to", "IN_SPRINT": "belongs_to",
       "CHILD_OF": "parent_of", "BLOCKS": "blocks", "DEPENDS_ON": "depends_on", "RELATES_TO": "relates_to"}
REL.update({"LINKED_TO": "relates_to", "RELATES": "relates_to", "REFERENCES": "references",
            "ASSIGNED_TO": "assigned_to"})
REL_PATTERN = "|".join(REL)
SOURCES = {"documentation": ("Documentation", "documentationProjectIds"),
           "requirement": ("Requirements", "requirementsProjectIds"), "meeting": ("MeetingNotes", "meetingProjectIds")}


def projections(scope, fresh):
    yield "project", "UNWIND $projects AS pid", "true", "'project:' + pid", "pid", "pid", "null", {}
    if scope.jiraConnectionId and scope.jiraCloudId and scope.jiraProjectKeys:
        for kind, label, predicate, name, key in (
            ("jira_project", "Project", "n.key IN $keys", "coalesce(n.name,n.key)", "n.key"),
            ("jira_issue", "WorkItem", "n.project_key IN $keys AND toLower(coalesce(n.issuetype,'')) <> 'bug'", "coalesce(n.summary,n.key)", "n.project_key"),
            ("jira_bug", "WorkItem", "n.project_key IN $keys AND toLower(n.issuetype) = 'bug'", "coalesce(n.summary,n.key)", "n.project_key"),
            ("jira_sprint", "Sprint", "size(sprintKeys)>0", "coalesce(n.name,toString(n.id))", "head(sprintKeys)"),
        ):
            match = f"MATCH (n:{label} {{tenant_id:$tenant}})"
            if label == "Sprint":
                match += (" MATCH (w:WorkItem {tenant_id:$tenant,jira_site_id:$cloud})-[:IN_SPRINT]->(n)"
                          " WHERE w.project_key IN $keys WITH n,min(w.project_key) AS sk WITH n,[sk] AS sprintKeys")
            yield kind, match, f"{JIRA} AND {predicate}", "n.uid", name, "null", key, {}
    for kind, label, name in (("github_repository", "GitHubRepository", "n.full_name"),
                              ("github_commit", "Commit", "coalesce(n.message,n.sha)"),
                              ("github_pull_request", "PullRequest", "coalesce(n.title,toString(n.number))"),
                              ("github_file", "CodeFile", "n.path")):
        bindings = scope.gitHubCodeBindingIds if kind == "github_file" else scope.gitHubActivityBindingIds
        if bindings:
            yield kind, f"MATCH (n:{label} {{tenant_id:$tenant}})", GITHUB, "n.uid", name, "n.syntrace_project_id", "null", {"bindings": bindings}
    if fresh:
        for kind, (source_kind, field) in SOURCES.items():
            allowed = getattr(scope, field)
            if allowed:
                yield (kind, "MATCH (n:KnowledgeSource {tenant_id:$tenant, kind:$sourceKind})",
                       PROJECT + " AND n.syntrace_project_id IN $allowed AND n.version > 0 AND n.source_id IS NOT NULL",
                       "n.uid", "n.title", "n.syntrace_project_id", "null", {"sourceKind": source_kind, "allowed": allowed})


def candidates(tx, req, params, fresh, mode, frontier, take):
    result = []
    for kind, match, guard, ident, label, project, jira, extra in projections(req.scope, fresh):
        if mode != "root" and req.nodeType and req.nodeType != kind:
            continue
        virtual = kind == "project"
        fields = f"{ident} AS id, {label} AS label, {project} AS projectId, {jira} AS jiraProjectKey"
        fields += ", " + ("n.binding_id" if kind.startswith("github_") else "null") + " AS bindingId"
        fields += (", n.source_id AS sourceId, n.version AS sourceVersion" if kind in SOURCES
                   else ", null AS sourceId, null AS sourceVersion")
        variables = "pid" if virtual else "n"
        constraint = "true"
        if mode == "root":
            constraint = "id = $root"
        elif mode == "neighbors":
            constraint = ("id IN $projectParents" if virtual else
                          f"('project:' + projectId IN $frontier OR EXISTS {{ MATCH (n)-[:{REL_PATTERN}]-(f) "
                          "WHERE f.tenant_id=$tenant AND f.uid IN $frontier })")
        else:
            constraint = "(toLower(label) CONTAINS $search OR toLower(id) CONTAINS $search"
            if kind in ("jira_issue", "jira_bug"):
                constraint += " OR toLower(n.key) CONTAINS $search"
            constraint += ")"
        query = (match + " WITH * WHERE " + guard + f" WITH {variables}, {fields} WHERE ({constraint}) "
                 "AND NOT id IN $seen AND id IS NOT NULL AND label IS NOT NULL "
                 "RETURN id,label,projectId,jiraProjectKey,bindingId,sourceId,sourceVersion ORDER BY id LIMIT $take")
        rows = tx.run(query, **params, **extra, root=req.rootNodeId, frontier=list(frontier),
                      projectParents=["project:" + row["projectId"] for row in frontier.values() if row["projectId"]],
                      take=take)
        for row in rows:
            node = dict(row)
            clean = "".join(c if c.isprintable() else " " for c in node["label"])
            node["label"] = " ".join(clean.split())[:500]
            if node["label"] and len(node["id"]) <= 512:
                result.append(dict(node, type=kind, subLabel=None))
    return sorted(result, key=lambda n: n["id"])


def read(request):
    scope = request.scope
    projects = sorted(p for p in set(scope.projectIds) if not scope.selectedProjectId or p == scope.selectedProjectId)
    params = dict(tenant=scope.companyId, projects=projects, cloud=scope.jiraCloudId,
                  connection=scope.jiraConnectionId, keys=scope.jiraProjectKeys,
                  search=(request.search or "").strip().lower(), seen=[])

    def work(tx):
        needs_knowledge = bool(projects and any(getattr(scope, field) for _, field in SOURCES.values()))
        fresh = True
        if needs_knowledge:
            cursor = tx.run("OPTIONAL MATCH (c:KnowledgeCursor {tenant_id:$t}) RETURN coalesce(max(c.after),0) AS v",
                            t=scope.companyId).single()["v"]
            fresh = cursor == scope.knowledgePublicationRevision
        incomplete_sync = False
        bindings = sorted(set(scope.gitHubActivityBindingIds) | set(scope.gitHubCodeBindingIds))
        if bindings and projects:
            row = tx.run("MATCH (r:GitHubRepository {tenant_id:$t}) WHERE r.syntrace_project_id IN $p "
                         "AND r.binding_id IN $b RETURN collect(DISTINCT CASE WHEN r.last_sync_at IS NOT NULL "
                         "AND size(coalesce(r.partial_reasons, []))=0 THEN r.binding_id END) AS complete",
                         t=scope.companyId, p=projects, b=bindings).single()
            incomplete_sync = set(row["complete"]) != set(bindings)
        nodes = {}
        frontier = {}
        limited = False
        stages = (["root"] + ["neighbors"] * request.depth) if request.rootNodeId else ["search"]
        for mode in stages:
            remaining = request.limit - len(nodes)
            params["seen"] = list(nodes)
            found = candidates(tx, request, params, fresh, mode, frontier, remaining + 1) if projects else []
            limited |= len(found) > remaining
            frontier = {n["id"]: n for n in found[:remaining]}
            nodes.update(frontier)
            if not frontier:
                break
        edges = set()
        for node in nodes.values():
            project = "project:" + (node["projectId"] or "")
            if project in nodes and node["id"] != project:
                edges.add((project, node["id"], "contains"))
        ids = [n["id"] for n in nodes.values() if n["type"] != "project"]
        cap = request.limit * 4
        if ids:
            rows = tx.run(f"UNWIND $ids AS id MATCH (a {{tenant_id:$tenant, uid:id}})-[r:{REL_PATTERN}]->"
                          "(b {tenant_id:$tenant}) WHERE b.uid IN $ids AND a.uid <> b.uid "
                          "RETURN DISTINCT a.uid AS a,b.uid AS b,type(r) AS rel ORDER BY a,b,rel LIMIT $take",
                          ids=ids, tenant=scope.companyId, take=cap+1)
            for row in rows:
                a, b, rel = row.values("a", "b", "rel")
                edges.add((b, a, REL[rel]) if rel == "CHILD_OF" else (a, b, REL[rel]))
        limited |= len(edges) > cap
        return dict(contractVersion=1, scopeRevision=request.scopeRevision, companyId=scope.companyId,
                    employeeId=scope.employeeId, state="partial" if limited or not fresh or incomplete_sync else "available",
                    limited=limited, nodes=list(nodes.values()),
                    edges=[dict(sourceId=a,targetId=b,type=r) for a,b,r in sorted(edges)[:cap]])
    with get_driver().session() as session:
        return session.execute_read(work)
