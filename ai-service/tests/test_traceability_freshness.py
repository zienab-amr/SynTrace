"""SQL freshness and lifecycle races. Neo4j integration uses isolated random tenants."""
from unittest.mock import Mock, patch
from uuid import UUID

import pytest

from syntrace_ai import lifecycle
from syntrace_ai.workers import traceability_sync as store
from syntrace_ai.workers.ai_consumer import EventProcessor
from syntrace_ai.workers.traceability_worker import (
    Changed, Checkpoint, FeedError, MissingCompany, Suspended, validate_current,
)
from test_company_purge import event
from test_traceability_sync import Lab, graph, pytestmark as neo4j_only


@pytest.mark.parametrize("field,value", [
    ("companyId", "other"), ("lifecycleRevision", "a"*32), ("snapshotCursor", 9),
    ("snapshotCursor", 5.0), ("valid", False), ("contractVersion", 2),
])
def test_fence_rejects_wrong_envelope(field, value):
    feed = Mock()
    response = dict(companyId="co", lifecycleRevision="initial", snapshotCursor=5,
                    valid=True, contractVersion=1)
    feed.get.return_value = response
    validate_current(feed, Checkpoint("co", 5, "initial"))
    response[field] = value
    with pytest.raises(FeedError):
        validate_current(feed, Checkpoint("co", 5, "initial"))


@pytest.mark.parametrize("error", [lifecycle.Missing, lifecycle.Inactive, lifecycle.Unavailable])
def test_inactive_or_unreachable_never_opens_graph(error):
    backend, driver = Mock(), Mock()
    with patch.object(lifecycle, "revision", side_effect=error):
        with pytest.raises(error):
            store.sync_company(backend, driver, "co")
    backend.get.assert_not_called()
    driver.session.assert_not_called()


@neo4j_only
@pytest.mark.parametrize("error", [Changed, Suspended, MissingCompany, FeedError])
def test_final_fence_rolls_back_all_changes(graph, error):
    driver, tenant, q = graph
    feed = Lab()
    store.project_company(feed,driver,tenant)
    feed.cursor = 6
    feed.withdrawn = True
    before = q("MATCH (c:TraceabilityCheckpoint {tenant_id:$t}) RETURN properties(c) AS checkpoint")
    checks = []
    def fence(path, data):
        if path == "snapshot/validate":
            checks.append(path)
            if len(checks)==2:
                raise error
    feed.change = fence
    with pytest.raises(error):
        store.project_company(feed,driver,tenant)
    assert len(checks)==2
    assert before == q("MATCH (c:TraceabilityCheckpoint {tenant_id:$t}) RETURN properties(c) AS checkpoint")
    assert q("MATCH (n:TraceCurrent {tenant_id:$t}) RETURN n.requirement_id AS id")
    feed.change = lambda *_: None
    store.project_company(feed,driver,tenant)
    assert not q("MATCH (n:TraceCurrent {tenant_id:$t}) RETURN n")


@neo4j_only
def test_pending_link_cannot_attach_from_a_stale_snapshot(graph):
    driver, tenant, q = graph
    feed = Lab()
    def jira(path, data):
        if data.get("kind") == "jiraLinks":
            data["items"][0].update(jiraCloudId="site",issueExternalId="100")
    feed.change = jira
    store.project_company(feed,driver,tenant)
    q("CREATE (:WorkItem {uid:$t,tenant_id:$t,jira_site_id:'site',jira_id:'100'})")
    def revoked(path, data):
        if path=="snapshot/validate":
            raise Changed
    feed.change = revoked
    with pytest.raises(Changed):
        store.project_company(feed,driver,tenant)
    assert not q("MATCH (:RequirementJiraLink {tenant_id:$t})-[:TRACE_ISSUE]->(w) RETURN w")


@neo4j_only
def test_restored_company_rollback_during_purge(graph):
    driver, tenant, q = graph
    store.project_company(Lab(),driver,tenant)
    processor = EventProcessor(session_factory=driver.session)
    deleted = event("CompanyDeleted", tenant)
    with patch.object(lifecycle,"revision",side_effect=[lifecycle.Missing(),lifecycle.Missing(),"a"*32]):
        assert processor.process(deleted).action == "retry"
    assert q("MATCH (n:TraceCurrent {tenant_id:$t}) RETURN n.requirement_id")
    with patch.object(lifecycle,"revision",return_value="a"*32):
        assert processor.process(deleted).action == "ack"
    assert q("MATCH (n:TraceabilityCheckpoint {tenant_id:$t}) RETURN n.cursor")
    with patch.object(lifecycle,"revision",side_effect=lifecycle.Missing):
        assert processor.process(deleted).action == "ack"
    assert not q("MATCH (n {tenant_id:$t}) RETURN n")


@neo4j_only
def test_volume_late_failure_after_multiple_write_chunks(graph):
    driver, tenant, q = graph
    class Many(Lab):
        def get(self,path,**params):
            if params.get("kind")!="testExecutions":
                return super().get(path,**params)
            offset=params["offset"]
            page=super().get(path,**dict(params,offset=0))
            page.update(offset=offset,nextOffset=offset+1 if offset<1000 else None)
            page["items"][0].update(executionId=str(UUID(int=offset+100)),sequence=offset+1)
            return page
    feed=Many()
    with pytest.raises(FeedError):
        store.project_company(feed,driver,tenant,max_requests=800)
    assert not q("MATCH (n {tenant_id:$t}) RETURN n")
    store.project_company(feed,driver,tenant)
    assert q("MATCH (n:RequirementTestExecution {tenant_id:$t}) RETURN count(n) AS total")==[dict(total=1001)]
    feed.cursor=6
    checks=[]
    def stop(path, data):
        if path=="snapshot/validate":
            checks.append(path)
            if len(checks)==2:
                raise Changed
    feed.change=stop
    with pytest.raises(Changed):
        store.project_company(feed,driver,tenant)
    assert q("MATCH (n:TraceabilityCheckpoint {tenant_id:$t}) RETURN n.cursor AS c")==[dict(c=5)]
    assert q("MATCH (n:RequirementTestExecution {tenant_id:$t}) RETURN count(n) AS total")==[dict(total=1001)]
