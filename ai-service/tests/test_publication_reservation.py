"""Run against a lab Neo4j with PUBLICATION_CONSTRAINT from setup_constraints installed."""
import os
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient

from syntrace_ai import lifecycle
from syntrace_ai.api.ai_service import app
from syntrace_ai.graph.query_engine import AccessContext, get_driver
from syntrace_ai.meetings import meeting_notes, publication
from syntrace_ai.meetings.errors import MeetingError

pytestmark = pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1", reason="requires a lab Neo4j")
HEADERS = {"X-Internal-Api-Key": "test-only", "X-Correlation-Id": "attempt-1"}
PATH = "/meetings/source-1/drafts/draft-1/publication-reservation"


def seed(tenant, suffix="1"):
    with get_driver().session() as session:
        session.run("""
            CREATE (s:Source {uid:$uid, source_id:$source, tenant_id:$tenant, project_key:'PROJECT-1',
                              status:'approved'})
            CREATE (s)-[:HAS_ITEM]->(i:MeetingItem {uid:$item, source_uid:$uid, tenant_id:$tenant,
                   project_key:'PROJECT-1', status:'approved', needs_review:false})
            CREATE (i)-[:HAS_DRAFT]->(d:DraftTask {uid:$draft, source_uid:$uid, tenant_id:$tenant,
                   project_key:'PROJECT-1', status:'approved', revision:3, title:'Payment',
                   acceptance:['Card accepted'], subtasks:'[{"title":"Form"}]', jira_label:$draft})
            """, tenant=tenant, source="source-" + suffix,
            uid=meeting_notes.source_uid(tenant, "source-" + suffix),
            item=tenant + ":item-" + suffix, draft=tenant + ":draft-" + suffix).consume()


def cleanup(tenant):
    with get_driver().session() as session:
        session.run("MATCH (n {tenant_id:$tenant}) DETACH DELETE n", tenant=tenant).consume()


@pytest.fixture
def data(monkeypatch):
    monkeypatch.setenv("AI_API_KEY", "test-only")
    monkeypatch.setattr(lifecycle, "revision", lambda _: "active-v1")
    tenant = "reserve-test-" + uuid4().hex
    seed(tenant)
    try:
        yield dict(companyId=tenant, reviewerId="reviewer", projectKey="project-1",
                   allowedProjects=["project-1"], contractVersion=1, approvedRevision=3,
                   publicationId=str(uuid4()), itemId=tenant + ":item-1", cloudId="cloud",
                   payloadFingerprint="A" * 64, jiraProjectKey="SYNT", jiraProjectId="10001",
                   parentIssueId=None, parentIssueKey=None,
                   expectedDraft=dict(title="Payment", description=None, acceptance=["Card accepted"],
                                      jiraLabel=tenant + ":draft-1",
                                      subtasks=[dict(ordinal=0, title="Form", tag=None, assignee=None)]))
    finally:
        cleanup(tenant)


def put(data, suffix="1", **changes):
    path = PATH.replace("source-1", "source-" + suffix).replace("draft-1", data["companyId"] + ":draft-" + suffix)
    return TestClient(app).put(path, headers=HEADERS, json={**data, **changes})


def read(data):
    with get_driver().session() as session:
        return session.run("MATCH (d:DraftTask {tenant_id:$t}) WHERE d.publication_id IS NOT NULL "
                           "RETURN d.publication_id, d.publication_reserved_at, d.publication_identity",
                           t=data["companyId"]).values()


def race(*calls):
    barrier = Barrier(len(calls))

    def run(call):
        barrier.wait(timeout=10)
        return call().status_code

    with ThreadPoolExecutor(max_workers=len(calls)) as pool:
        return sorted(pool.map(run, calls))


def test_identical_race_and_fresh_driver(data, monkeypatch):
    assert race(*[lambda: put(data)] * 4) == [200] * 4
    saved = read(data)
    assert len(saved) == 1 and saved[0][0] == data["publicationId"]
    from neo4j import GraphDatabase
    with GraphDatabase.driver(os.environ["NEO4J_URI"], auth=(
            os.environ["NEO4J_USER"], os.environ["NEO4J_PASSWORD"])) as driver:
        monkeypatch.setattr(publication, "get_driver", lambda: driver)
        assert put(data).json()["state"] == "reserved"
    assert read(data) == saved


def test_competing_reservations(data):
    assert race(lambda: put(data), lambda: put(data, publicationId=str(uuid4()))) == [200, 409]
    assert len(read(data)) == 1


def test_same_publication_cannot_claim_another_draft(data):
    t = data["companyId"]
    seed(t, "2")
    second = dict(data, itemId=t + ":item-2", expectedDraft=dict(data["expectedDraft"], jiraLabel=t + ":draft-2"))
    assert race(lambda: put(data), lambda: put(second, "2")) == [200, 409]
    assert len(read(data)) == 1


def test_rejected_payloads_and_scope(data):
    for change in [dict(approvedRevision=2), dict(parentIssueId="1", parentIssueKey="SYNT-1")]:
        assert put(data, **change).status_code == 409
    for change in [dict(title="other"), dict(acceptance=[]), dict(jiraLabel="other"),
                   dict(description="other"), dict(subtasks=[])]:
        assert put(data, expectedDraft=dict(data["expectedDraft"], **change)).status_code == 409
    assert put(data, companyId="unrelated").status_code == 404
    assert put(data, itemId="unrelated").status_code == 404
    assert put(data, projectKey="other", allowedProjects=["other"]).status_code == 404
    assert read(data) == []


def test_identity_is_pinned(data):
    assert put(data).status_code == 200
    saved = read(data)
    for change in [dict(cloudId="other"), dict(jiraProjectId="2"), dict(reviewerId="other"),
                   dict(jiraProjectKey="OTHER"), dict(payloadFingerprint="B" * 64)]:
        assert put(data, **change).status_code == 409
    assert read(data) == saved


@pytest.mark.parametrize("mutation", ["s.status='pending_review'", "i.status='pending'",
    "i.needs_review=true", "d.status='pending'", "d.stale=true", "d.status='published'",
    "d.jira_key='SYNT-1'"])
def test_ineligible_or_legacy(data, mutation):
    with get_driver().session() as session:
        session.run("MATCH (s:Source {tenant_id:$t})-[:HAS_ITEM]->(i)-[:HAS_DRAFT]->(d) SET " + mutation,
                    t=data["companyId"]).consume()
    assert put(data).status_code == 409
    assert not read(data)


def test_delete_and_parent_conflict(data):
    assert put(data).status_code == 200
    with pytest.raises(MeetingError) as caught:
        meeting_notes.delete_source(AccessContext(data["companyId"], ("PROJECT-1",)), "source-1")
    assert caught.value.status == 409
    assert put(data, parentIssueId="101", parentIssueKey="SYNT-1").status_code == 200
    assert put(data, parentIssueId="102", parentIssueKey="SYNT-1").status_code == 409
    assert put(data).status_code == 409


def test_lifecycle_change_rolls_back(data, monkeypatch):
    generations = iter(["1", "1", "2"])
    monkeypatch.setattr(lifecycle, "revision", lambda _: next(generations))
    assert put(data).status_code == 403
    assert not read(data)

def test_schema_required_before_accepting_requests(data, monkeypatch):
    monkeypatch.setattr(publication, "_schema_ready", lambda _: False)
    assert put(data).status_code == 503
    assert not read(data)


def test_real_review_then_reserve(data):
    tenant = data["companyId"]
    ctx = AccessContext(tenant, ("PROJECT-1",))
    with get_driver().session() as session:
        session.run("""
            MATCH (s:Source {tenant_id:$t})-[:HAS_ITEM]->(i)-[:HAS_DRAFT]->(d)
            SET d.status='pending', d.revision=2, i.type='requirement', i.text='Payment'
            """, t=tenant).consume()
    draft_id = tenant + ":draft-1"
    result = meeting_notes.review_draft(ctx, "source-1", draft_id, 2, {}, True, "reviewer")
    assert result["items"][0]["drafts"][0]["revision"] == 3
    assert put(data).status_code == 200
    with pytest.raises(MeetingError):
        meeting_notes.review_draft(ctx, "source-1", draft_id, 3, {"title": "Changed"}, False, "reviewer")
    assert put(data).status_code == 200
