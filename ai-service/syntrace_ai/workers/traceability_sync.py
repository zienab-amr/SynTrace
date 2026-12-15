"""Apply only complete company snapshots. No assistant or employee response is an input."""
import logging
import os
import re
import time
from collections import defaultdict
from uuid import uuid4

from syntrace_ai import lifecycle
from syntrace_ai.graph.traceability import schema_statements
from syntrace_ai.workers.traceability_worker import Backend, Changed, KINDS, Checkpoint, require, sync_once, validate_current

log = logging.getLogger("syntrace.traceability")
# Labels, key fields and relationship types are constants, never feed strings.
RECORDS = {
    "versions": ("TraceSnapshotVersion", "TRACE_VERSION"),
    "jiraLinks": ("RequirementJiraLink", "TRACE_JIRA"),
    "githubLinks": ("RequirementGitHubLink", "TRACE_GITHUB"),
    "testCases": ("RequirementTestCase", "TRACE_CASE"),
    "testExecutions": ("RequirementTestExecution", "TRACE_EXECUTION"),
    "defectLinks": ("RequirementDefectLink", "TRACE_DEFECT"),
    "deliveryDecisions": ("RequirementDeliveryDecision", "TRACE_DECISION"),
}
SCOPE_KEYS = ("syntrace_project_id", "source_id", "requirement_id")


def _props(row):
    return {re.sub(r"(?<!^)(?=[A-Z][a-z]|(?<=[a-z])[A-Z])", "_", k).lower(): v
            for k, v in row.items() if isinstance(v, (str, int, bool))
            and k not in ("recordedFingerprint", "quote", "requirement", "companyId")}


def _prepare(batch):
    rows = defaultdict(list)
    for req, records in batch.requirements:
        target = (req["projectId"], req["sourceId"], req["requirementId"])
        require(any(target[:len(scope)] == scope for scope in batch.scopes))
        require(set(records) == set(KINDS))
        info = batch.availability[target[0]]
        context = dict(tenant_id=batch.checkpoint.company, syntrace_project_id=target[0],
                       source_id=target[1], requirement_id=target[2])
        rows["requirements"].append(dict(**context, source_version=req["sourceVersion"],
                                          evidence_id=req["evidenceId"], jira_state=info["jira"]["state"],
                                          github_state=info["github"]["state"]))
        for kind, items in records.items():
            for item in items:
                row = _props(item)
                row.update(context)
                if kind == "deliveryDecisions":
                    row["evaluation_state"] = "notEvaluated"
                if kind == "githubLinks":
                    version = item.get("currentGitHubSourceVersion")
                    if not version or version != item.get("confirmedGitHubSourceVersion") or item["evidenceId"] != req["evidenceId"]:
                        row["state"] = "needsReview"
                rows[kind].append(row)
    return rows


def _clear(tx, tenant, scopes):
    # Only the SQL replica's own children are disposable. Never detach a shared
    # WorkItem, KnowledgeEvidence, or the root used by the publication worker.
    filters = [dict(zip(SCOPE_KEYS, scope)) for scope in scopes]
    for label, operation in (
        ("TraceProjection", "DETACH DELETE n"),
        ("TraceCurrent", """REMOVE n:TraceCurrent
            REMOVE n.syntrace_project_id,n.source_id,n.source_version,n.evidence_id,n.jira_state,n.github_state
            WITH n WHERE NOT (n)--() DELETE n"""),
    ):
        tx.run(f"""MATCH (n:{label} {{tenant_id:$tenant}})
            WHERE any(s IN $scopes WHERE all(k IN keys(s) WHERE n[k]=s[k]))
            {operation}""", tenant=tenant, scopes=filters).consume()


def _insert(tx, rows):
    for kind in ("requirements", *KINDS):
        if not rows[kind]:
            continue
        if kind == "requirements":
            query = """MERGE (n:TraceRequirement {tenant_id:r.tenant_id, requirement_id:r.requirement_id})
                       SET n:TraceCurrent, n += r"""
        else:
            label, edge = RECORDS[kind]
            if kind == "versions":
                parent = "MATCH (p:TraceRequirement:TraceCurrent {tenant_id:r.tenant_id, requirement_id:r.requirement_id})"
            elif kind == "testExecutions":
                parent = """MATCH (p:RequirementTestCase {tenant_id:r.tenant_id,test_case_id:r.test_case_id})
                            WHERE p.requirement_id=r.requirement_id AND p.evidence_id=r.evidence_id
                            AND p.source_id=r.source_id AND p.source_version=r.source_version"""
            else:
                parent = """MATCH (p:TraceSnapshotVersion {tenant_id:r.tenant_id, requirement_id:r.requirement_id,
                            source_id:r.source_id, source_version:r.source_version, evidence_id:r.evidence_id})"""
            query = f"{parent} CREATE (n:{label}:TraceProjection) SET n = r CREATE (p)-[:{edge}]->(n)"
            if kind == "versions":
                query += """ FOREACH (_ IN CASE WHEN n.evidence_id=p.evidence_id AND n.source_version=p.source_version
                             THEN [1] ELSE [] END | CREATE (p)-[:TRACE_CURRENT]->(n))"""
        for offset in range(0,len(rows[kind]),500):
            part = rows[kind][offset:offset+500]
            result = tx.run("UNWIND $rows AS r " + query + " RETURN count(n) AS total", rows=part).single()
            require(result["total"] == len(part))


def _references(tx, tenant, rows):
    for start in range(0, max((len(rows[k]) for k in ("jiraLinks","defectLinks","githubLinks"))), 500):
        _reference_page(tx, tenant, {k: rows[k][start:start+500] for k in ("jiraLinks","defectLinks","githubLinks")})


def _reference_page(tx, tenant, rows):
    for kind in ("jiraLinks","defectLinks"):
        if rows[kind]:
            label = RECORDS[kind][0]
            tx.run(f"""UNWIND $rows AS r
                MATCH (l:{label} {{tenant_id:$tenant,link_id:r.link_id}})
                MATCH (w:WorkItem {{tenant_id:$tenant,jira_site_id:r.jira_cloud_id,jira_id:r.issue_external_id}})
                MERGE (l)-[:TRACE_ISSUE]->(w)""", tenant=tenant, rows=rows[kind]).consume()
    if rows["githubLinks"]:
        tx.run("""UNWIND $rows AS r
            MATCH (l:RequirementGitHubLink {tenant_id:$tenant,link_id:r.link_id})
            MATCH (g {tenant_id:$tenant,binding_id:r.binding_id,syntrace_project_id:r.syntrace_project_id})
            WHERE g.repository_id=r.repository_id AND g.source_version=r.current_git_hub_source_version
            AND coalesce(g.removed,false)=false AND (
                (g:Commit AND r.kind='commit' AND g.sha=r.entity_id) OR
                (g:PullRequest AND r.kind='pull_request' AND toString(g.number)=r.entity_id) OR
                (g:CodeFile AND r.kind='file' AND g.path=r.entity_id))
            MERGE (l)-[:TRACE_ITEM]->(g)""",tenant=tenant,rows=rows["githubLinks"]).consume()
    if rows["defectLinks"]:
        tx.run("""UNWIND $rows AS r
            MATCH (l:RequirementDefectLink {tenant_id:$tenant,link_id:r.link_id})
            MATCH (e:RequirementTestExecution {tenant_id:$tenant,execution_id:r.test_execution_id})
            WHERE e.requirement_id=l.requirement_id AND e.evidence_id=l.evidence_id
            MERGE (l)-[:TRACE_FAILURE]->(e)""",tenant=tenant,rows=rows["defectLinks"]).consume()


def _apply(tx, previous, generation, batch, rows, backend):
    stamp = batch.checkpoint
    tenant = stamp.company
    require(previous is None or previous.company == tenant)
    active = lifecycle.current_revision()
    if active is not None and active != stamp.lifecycle:
        raise Changed("organization revision changed before projection")
    # Force a write lock before reading the previous generation. The token also
    # prevents ABA when SQL is restored and the same cursor occurs again.
    locked = tx.run("""MERGE (c:TraceabilityCheckpoint {tenant_id:$tenant})
        SET c.lock_token=$token
        RETURN c.cursor AS cursor,c.lifecycle AS lifecycle,c.generation AS generation""",
        tenant=tenant, token=uuid4().hex).single()
    if (locked["generation"] != generation or locked["cursor"] != (previous.cursor if previous else None)
            or locked["lifecycle"] != (previous.lifecycle if previous else None)):
        raise Changed("concurrent traceability update")
    require(batch.scopes and (batch.scopes == [()] or
            (previous and previous.lifecycle == stamp.lifecycle and previous.cursor < stamp.cursor)))
    _clear(tx, tenant, batch.scopes)
    _insert(tx, rows)
    _references(tx, tenant, rows)
    # A newer SQL write may have landed while the transaction was waiting for
    # its lock or inserting rows. A failed fence rolls back the entire attempt.
    validate_current(backend, stamp)
    tx.run("""MATCH (c:TraceabilityCheckpoint {tenant_id:$tenant})
        SET c.cursor=$cursor,c.lifecycle=$revision,c.generation=c.lock_token REMOVE c.lock_token""",
        tenant=tenant,cursor=stamp.cursor,revision=stamp.lifecycle).consume()


def _resolve_pending(tx, stamp, generation, backend):
    # Jira and GitHub arrive on independent feeds. A missing target can appear
    # without changing the SQL cursor. Resolve only already-authorized link IDs.
    if lifecycle.current_revision() not in (None, stamp.lifecycle):
        raise Changed("organization revision changed")
    rows = defaultdict(list)
    for kind, edge in (("jiraLinks","TRACE_ISSUE"), ("defectLinks","TRACE_ISSUE"), ("githubLinks","TRACE_ITEM")):
        label = RECORDS[kind][0]
        rows[kind] = [r["props"] for r in tx.run(f"""
            MATCH (n:{label} {{tenant_id:$tenant}})
            WHERE NOT (n)-[:{edge}]->() RETURN properties(n) AS props""", tenant=stamp.company)]
    if not any(rows.values()):
        return
    # Serialize with replacements and discard data collected across a commit.
    locked = tx.run("""MATCH (c:TraceabilityCheckpoint {tenant_id:$tenant})
        SET c.lock_token=$token WITH c REMOVE c.lock_token RETURN c.generation AS generation""",
        tenant=stamp.company,token=uuid4().hex).single()
    if not locked or locked["generation"] != generation:
        raise Changed("projection changed before target resolution")
    _references(tx, stamp.company, rows)
    validate_current(backend, stamp)


def ensure_schema(driver):
    with driver.session() as session:
        for statement in schema_statements():
            session.run(statement).consume()
        session.run("CREATE INDEX trace_current_tenant IF NOT EXISTS FOR (n:TraceCurrent) ON (n.tenant_id)").consume()
        session.run("CREATE INDEX trace_projection_tenant IF NOT EXISTS FOR (n:TraceProjection) ON (n.tenant_id)").consume()


def project_company(backend, driver, company, **limits):
    with driver.session() as session:
        saved = session.run("""MATCH (c:TraceabilityCheckpoint {tenant_id:$tenant})
            RETURN c.cursor AS cursor,c.lifecycle AS lifecycle,c.generation AS generation""",tenant=company).single()
        previous = Checkpoint(company,saved["cursor"],saved["lifecycle"]) if saved else None
        generation = saved["generation"] if saved else None

        def replace(old, batch):
            require(batch.checkpoint.company == company)
            rows = _prepare(batch)
            lifecycle.execute_write(session, _apply, old, generation, batch, rows, backend)

        result = sync_once(backend, company, previous, replace, **limits)
        if result is None and previous is not None:
            lifecycle.execute_write(session, _resolve_pending, previous, generation, backend)
        return result


def sync_company(backend, driver, company, **limits):
    """Poll only active organizations. The deletion consumer owns tenant purge.

    A failed feed request or an incomplete discovery list is never a deletion
    event. CompanyDeleted and complete CompaniesSnapshot messages trigger the
    independent lifecycle check in EventProcessor.
    """
    with lifecycle.operation(company):
        return project_company(backend, driver, company, **limits)


def companies(backend, driver):
    # Include previously indexed companies even after their last publication is withdrawn.
    known = {c.strip() for c in os.getenv("TRACEABILITY_COMPANY_IDS", "").split(",") if c.strip()}
    with driver.session() as session:
        known.update(row["t"] for row in session.run("MATCH (c:TraceabilityCheckpoint) RETURN c.tenant_id AS t"))
    try:
        response = backend.session.get(backend.origin+"/api/internal/knowledge/companies",
            headers={"X-Internal-Api-Key":backend.key},timeout=(3,15),allow_redirects=False)
        if response.status_code == 200:
            payload = response.json()
            ids = payload.get("items") if isinstance(payload, dict) else payload
            require(isinstance(ids,list))
            known.update(c for c in ids if isinstance(c,str) and c.strip())
        else:
            log.warning("Company discovery HTTP %s",response.status_code)
    except Exception as exc:
        log.warning("Company discovery failed: %s",type(exc).__name__)
    return sorted(known)


def main():
    from syntrace_ai.graph.query_engine import get_driver
    driver = get_driver()
    backend = Backend()
    try:
        ensure_schema(driver)
        while True:
            for company in companies(backend,driver):
                try:
                    sync_company(backend, driver, company)
                except lifecycle.Inactive:
                    # Includes missing tenants pending an authoritative purge.
                    continue
                except Exception as exc:
                    log.warning("Traceability sync deferred: %s",type(exc).__name__)
            time.sleep(30)
    finally:
        backend.close()
        driver.close()


if __name__ == "__main__":
    main()
