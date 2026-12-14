"""Disposable tenants only. Set NEO4J_INTEGRATION=1 on a lab graph."""
import os
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from uuid import uuid4

import pytest

from syntrace_ai.graph import ingest
from syntrace_ai.graph.query_engine import get_driver
from syntrace_ai.workers import traceability_sync as store
from syntrace_ai.workers.traceability_worker import Changed, FeedError
from test_traceability_worker import Feed, RID, SRC

pytestmark = pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1", reason="requires lab Neo4j")


class Lab(Feed):
    def __init__(self):
        super().__init__()
        self.cursor = 5
        self.withdrawn = False
        self.github_version = 1

    def get(self,path,**params):
        tenant = params["companyId"]
        if path == "changes":
            return dict(contractVersion=1,companyId=tenant,lifecycleRevision="initial",
                        highWatermark=self.cursor,hasMore=False,nextCursor=self.cursor,
                        items=[dict(cursor=self.cursor,companyId=tenant,projectId="p",
                                    sourceId=SRC,requirementId=RID)])
        params["companyId"] = "co"
        if "snapshotCursor" in params:
            params["snapshotCursor"] = 5
        data = super().get(path,**params)
        data["companyId"] = tenant
        data["highWatermark" if path=="contract" else "snapshotCursor"] = self.cursor
        if self.withdrawn and path=="snapshot":
            data["items"] = []
        if params.get("kind")=="githubLinks":
            data["items"][0].update(bindingId="b",entityId="sha",repositoryId="repo",kind="commit",
                                    confirmedGitHubSourceVersion=1,currentGitHubSourceVersion=self.github_version,
                                    state="confirmed")
        return data


@pytest.fixture
def graph():
    driver=get_driver()
    store.ensure_schema(driver)
    t="test-projection-"+uuid4().hex
    with driver.session() as session:
        def query(statement):
            return session.run(statement,t=t,r=RID).data()
        try:
            yield driver,t,query
        finally:
            query("MATCH (n {tenant_id:$t}) DETACH DELETE n")


def test_replay_change_withdraw_and_shared_knowledge(graph):
    driver,t,q=graph
    feed=Lab()
    q("CREATE (:TraceRequirement {tenant_id:$t,requirement_id:$r})-[:HAS_VERSION]->"
      "(:TraceRequirementVersion:KnowledgeEvidence {tenant_id:$t, uid:$t})")
    q("CREATE (:Commit {tenant_id:$t,uid:$t,sha:'sha',source_version:1,repository_id:'repo',"
      "binding_id:'b',syntrace_project_id:'p'})")
    store.project_company(feed,driver,t)
    assert q("MATCH (c:RequirementGitHubLink {tenant_id:$t})-[:TRACE_ITEM]->(:Commit) RETURN c.state AS s")==[dict(s="confirmed")]
    assert store.project_company(feed,driver,t) is None
    feed.cursor=2**53+31
    feed.github_version=2
    store.project_company(feed,driver,t)
    assert q("MATCH (n:RequirementGitHubLink {tenant_id:$t}) RETURN n.state AS s")==[dict(s="needsReview")]
    assert not q("MATCH (n:RequirementGitHubLink {tenant_id:$t})-[:TRACE_ITEM]->() RETURN n")
    assert q("MATCH (n:TraceabilityCheckpoint {tenant_id:$t}) RETURN n.cursor AS c")==[dict(c=feed.cursor)]
    with driver.session() as session:
        session.execute_write(ingest.delete_tenant,t,keep_labels=ingest.MEETING_LABELS)
    assert q("MATCH (n:RequirementJiraLink {tenant_id:$t}) RETURN n.link_id AS k")==[dict(k="opaque:jiraLinks")]
    feed.withdrawn=True
    feed.cursor+=1
    store.project_company(feed,driver,t)
    assert not q("MATCH (n {tenant_id:$t}) WHERE n:TraceProjection OR n:TraceCurrent RETURN n")
    assert q("MATCH (n:TraceRequirement {tenant_id:$t})-[:HAS_VERSION]->(:KnowledgeEvidence) RETURN n.requirement_id AS id")==[dict(id=RID)]


def test_rollback_then_restart_and_orphan(graph,monkeypatch):
    driver,t,q=graph
    feed=Lab()
    store.project_company(feed,driver,t)
    feed.cursor=6
    def fail(*args):
        raise RuntimeError("simulated interruption before checkpoint")
    with monkeypatch.context() as patch:
        patch.setattr(store,"_references",fail)
        with pytest.raises(RuntimeError):
            store.project_company(feed,driver,t)
    assert q("MATCH (n:TraceabilityCheckpoint {tenant_id:$t}) RETURN n.cursor AS c")==[dict(c=5)]
    assert q("MATCH (n:TraceCurrent {tenant_id:$t})-[:TRACE_CURRENT]->()-[:TRACE_CASE]->()-[:TRACE_EXECUTION]->(e) RETURN count(e) AS n")==[dict(n=2)]
    def orphan(path,data):
        if data.get("kind")=="testExecutions":
            data["items"][0]["testCaseId"]=str(uuid4())
    feed.change=orphan
    with pytest.raises(FeedError):
        store.project_company(feed,driver,t)
    assert q("MATCH (n:TraceabilityCheckpoint {tenant_id:$t}) RETURN n.cursor AS c")==[dict(c=5)]
    feed.change=lambda *_:None
    store.project_company(feed,driver,t)
    assert q("MATCH (n:TraceabilityCheckpoint {tenant_id:$t}) RETURN n.cursor AS c")==[dict(c=6)]
    assert q("MATCH (n:RequirementTestExecution {tenant_id:$t}) RETURN count(n) AS c")==[dict(c=2)]


def test_two_replicas_do_not_overwrite_each_other(graph):
    driver,t,q=graph
    store.project_company(Lab(),driver,t)
    barrier=Barrier(2,timeout=20)
    def attempt(cursor):
        feed=Lab()
        feed.cursor=cursor
        def pause(path,data):
            if path=="snapshot/validate":
                # Synchronize before either writer takes the Neo4j lock.
                feed.change=lambda *_:None
                barrier.wait()
        feed.change=pause
        try:
            store.project_company(feed,driver,t)
            return cursor
        except Changed:
            return None
    with ThreadPoolExecutor(2) as pool:
        winners=[n for n in pool.map(attempt,[6,7]) if n is not None]
    assert len(winners)==1
    assert q("MATCH (c:TraceabilityCheckpoint {tenant_id:$t}) RETURN c.cursor AS c")==[dict(c=winners[0])]
    assert q("MATCH (n:RequirementJiraLink {tenant_id:$t}) RETURN count(n) AS n")==[dict(n=1)]

def test_late_jira_target_reconciles_without_cursor_change(graph):
    driver,t,q=graph
    feed=Lab()
    def jira(path,data):
        if data.get("kind")=="jiraLinks":
            data["items"][0].update(jiraCloudId="site",issueExternalId="100")
    feed.change=jira
    store.project_company(feed,driver,t)
    q("CREATE (:WorkItem {uid:$t+'wrong',tenant_id:$t,jira_site_id:'other',jira_id:'100'})")
    assert store.project_company(feed,driver,t) is None
    assert not q("MATCH (:RequirementJiraLink {tenant_id:$t})-[:TRACE_ISSUE]->(w) RETURN w")
    q("CREATE (:WorkItem {uid:$t,tenant_id:$t,jira_site_id:'site',jira_id:'100'})")
    for _ in range(2):
        assert store.project_company(feed,driver,t) is None
    assert q("MATCH (:RequirementJiraLink {tenant_id:$t})-[:TRACE_ISSUE]->(w) RETURN w.uid AS id")==[dict(id=t)]
