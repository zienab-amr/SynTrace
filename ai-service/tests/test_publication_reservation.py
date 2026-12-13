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


def prepare_label(tenant):
    label = meeting_notes.jira_label(tenant + ":draft-1")
    with get_driver().session() as session:
        session.run("MATCH (d:DraftTask {tenant_id:$t}) SET d.jira_label=$label",
                    t=tenant, label=label).consume()
    return label


def webhook(tenant, publication_id, *, issue_id="101", key="SYNT-1", step=0,
            site="cloud", project_id="10001", subtask=False, extra=None, label=None):
    from syntrace_ai.graph import ingest
    labels = ["from-meeting", label or meeting_notes.jira_label(tenant + ":draft-1")]
    if step is not None:
        labels.append("syntrace-meeting-" + publication_id.replace("-", "") + "-" + str(step))
    if extra:
        labels.append(extra)
    issue = {"id": issue_id, "key": key, "fields": {
        "summary": "Payment", "labels": labels, "project": {"key": "SYNT", "id": project_id},
        "status": {"name": "To Do", "statusCategory": {"key": "new"}},
        "issuetype": {"name": "Task", "subtask": subtask}, "updated": "2026-12-01T10:00:00.000+0000"}}
    with get_driver().session() as session:
        session.execute_write(lambda tx: ingest.upsert_issue_detailed(
            tx, issue, tenant, payload_mode="full", site_id=site, authoritative=True,
            browse_base="https://example.invalid"))


def linked(data):
    with get_driver().session() as session:
        return session.run("""
            MATCH (d:DraftTask {tenant_id:$t}) OPTIONAL MATCH (d)-[:PUBLISHED_AS]->(w)
            RETURN d.status, d.publication_state, d.publication_parent_id, d.jira_key, collect(w.jira_id)
            """, t=data["companyId"]).single(strict=True).values()


@pytest.fixture
def reserved(data):
    data["expectedDraft"]["jiraLabel"] = prepare_label(data["companyId"])
    assert put(data).status_code == 200
    return data


def test_webhook_before_continuation_and_duplicate_delivery(reserved):
    t, pid = reserved["companyId"], reserved["publicationId"]
    saved = read(reserved)
    webhook(t, pid)
    webhook(t, pid)
    assert linked(reserved) == ["published", "reserved", "101", "SYNT-1", ["101"]]
    assert put(reserved).status_code == 409
    assert put(reserved, parentIssueId="999", parentIssueKey="SYNT-1").status_code == 409
    for _ in range(2):
        result = put(reserved, parentIssueId="101", parentIssueKey="SYNT-1")
        assert result.status_code == 200
        assert result.json()["state"] == "reserved"
    assert read(reserved) == saved
    assert put(reserved, publicationId=str(uuid4())).status_code == 409


@pytest.mark.parametrize("change", [dict(site="other"), dict(project_id="999"), dict(step=1),
    dict(step=None), dict(subtask=True), dict(extra="syntrace-draft-unrelated"),
    dict(extra="syntrace-meeting-duplicate-0"), dict(publication_id=str(uuid4()))])
def test_reject_unrelated_webhook(reserved, change):
    webhook(reserved["companyId"], **{"publication_id": reserved["publicationId"], **change})
    assert linked(reserved) == ["approved", "reserved", None, None, []]


def test_late_event_and_conflicting_parent(reserved):
    t, pid = reserved["companyId"], reserved["publicationId"]
    assert put(reserved, parentIssueId="101", parentIssueKey="SYNT-1").status_code == 200
    webhook(t, pid, issue_id="102", key="SYNT-2")
    assert linked(reserved) == ["approved", "reserved", "101", None, []]
    webhook(t, pid)
    webhook(t, pid, issue_id="103", key="SYNT-3")
    assert linked(reserved) == ["published", "reserved", "101", "SYNT-1", ["101"]]


def test_legacy_link_cannot_be_republished(data):
    t = data["companyId"]
    data["expectedDraft"]["jiraLabel"] = prepare_label(t)
    webhook(t, data["publicationId"], step=None)
    assert linked(data) == ["published", None, None, "SYNT-1", ["101"]]
    assert put(data).status_code == 409


def test_review_and_removal_are_blocked_even_after_parent_event(reserved):
    t = reserved["companyId"]
    webhook(t, reserved["publicationId"])
    ctx = AccessContext(t, ("PROJECT-1",))
    before = read(reserved)
    for call in [
        lambda: meeting_notes.review_source(ctx, "source-1", delete=[t + ":item-1"]),
        lambda: meeting_notes.review_source(ctx, "source-1", delete=[t + ":draft-1"]),
        lambda: meeting_notes.review_draft(ctx, "source-1", t + ":draft-1", 3, {"title": "Different"}, False, "reviewer"),
        lambda: meeting_notes.delete_source(ctx, "source-1"),
    ]:
        with pytest.raises(MeetingError) as error:
            call()
        assert error.value.status == 409
    assert read(reserved) == before
    assert put(reserved, parentIssueId="101", parentIssueKey="SYNT-1").status_code == 200


def test_simultaneous_parent_and_continuation(reserved):
    t = reserved["companyId"]
    with ThreadPoolExecutor(max_workers=2) as pool:
        event = pool.submit(webhook, t, reserved["publicationId"])
        continuation = pool.submit(put, reserved, parentIssueId="101", parentIssueKey="SYNT-1")
        event.result(timeout=30)
        assert continuation.result(timeout=30).status_code == 200
    assert linked(reserved) == ["published", "reserved", "101", "SYNT-1", ["101"]]


def test_elapsed_time_does_not_unlock_or_allow_source_replacement(reserved):
    tenant = reserved["companyId"]
    ctx = AccessContext(tenant, ("PROJECT-1",))
    with get_driver().session() as session:
        session.run("MATCH (d:DraftTask {tenant_id:$t}) SET d.publication_reserved_at=datetime('2020-01-01T00:00:00Z')",
                    t=tenant).consume()
        with pytest.raises(MeetingError) as error:
            session.execute_write(meeting_notes._write_submitted,
                                  meeting_notes.source_uid(tenant, "source-1"), {"project_key": "PROJECT-1"}, ctx)
        assert error.value.status == 409
    saved = read(reserved)
    assert put(reserved, publicationId=str(uuid4())).status_code == 409
    assert put(reserved).status_code == 200
    assert read(reserved) == saved


def test_copied_draft_label_from_another_tenant_is_ignored(reserved):
    foreign = "other-reservation-" + uuid4().hex
    try:
        webhook(foreign, reserved["publicationId"], label=reserved["expectedDraft"]["jiraLabel"])
        assert linked(reserved) == ["approved", "reserved", None, None, []]
    finally:
        cleanup(foreign)


PARENT = {"stepIndex": 0, "issueId": "101", "issueKey": "SYNT-1"}
CHILD = {"stepIndex": 1, "issueId": "102", "issueKey": "SYNT-2"}


def finish(data, suffix="1", correlation="completion", **changes):
    t = data["companyId"]
    uri = f"/meetings/source-{suffix}/drafts/{t}:draft-{suffix}/publication-completion"
    payload = {k: v for k, v in data.items() if k not in ("expectedDraft", "parentIssueId", "parentIssueKey")}
    return TestClient(app).put(uri, headers={**HEADERS, "X-Correlation-Id": correlation},
                               json={**payload, "issues": [PARENT, CHILD], **changes})


def proof_count(data):
    with get_driver().session() as session:
        return session.run("MATCH (p:MeetingPublicationProof {tenant_id:$t}) RETURN count(p)",
                           t=data["companyId"]).single()[0]


@pytest.fixture
def ready(reserved):
    assert put(reserved, parentIssueId="101", parentIssueKey="SYNT-1").status_code == 200
    return reserved


def test_finish_requires_prior_reservation_and_parent(data):
    assert finish(data).status_code == 409
    assert put(data).status_code == 200
    assert finish(data).status_code == 409
    assert proof_count(data) == 0


def test_completion_after_webhook_and_concurrent_replay(ready):
    webhook(ready["companyId"], ready["publicationId"])
    assert race(*[lambda: finish(ready)] * 3) == [200, 200, 200]
    result = finish(ready, correlation="retry").json()
    assert result["state"] == "completed" and result["correlationId"] == "retry"
    assert result["issues"] == [PARENT, CHILD]
    assert linked(ready) == ["published", "completed", "101", "SYNT-1", ["101"]]
    assert put(ready, parentIssueId="101", parentIssueKey="SYNT-1").status_code == 409
    assert proof_count(ready) == 6


def test_completion_then_late_webhook(ready):
    assert finish(ready).status_code == 200
    webhook(ready["companyId"], ready["publicationId"])
    assert linked(ready) == ["published", "completed", "101", "SYNT-1", ["101"]]
    assert finish(ready).status_code == 200


@pytest.mark.parametrize("change,status", [
    (dict(companyId="other"), 404), (dict(allowedProjects=[]), 422),
    (dict(allowedProjects=["another"]), 403), (dict(reviewerId="other"), 409),
    (dict(itemId="other"), 404), (dict(cloudId="other"), 409),
    (dict(jiraProjectId="999"), 409), (dict(approvedRevision=4), 409),
    (dict(payloadFingerprint="B"*64), 409), (dict(publicationId=str(uuid4())), 409),
    (dict(issues=[PARENT]), 409), (dict(issues=[CHILD, PARENT]), 422),
    (dict(issues=[PARENT, dict(CHILD, issueKey="SYNT-1")]), 422),
    (dict(issues=[dict(PARENT, issueId="201"), CHILD]), 409),
    (dict(issues=[PARENT, CHILD, dict(stepIndex=2, issueId="103", issueKey="SYNT-3")]), 409),
])
def test_conflict_leaves_reservation_intact(ready, change, status):
    assert finish(ready, **change).status_code == status
    assert linked(ready)[1] == "reserved"
    assert proof_count(ready) == 0


def test_conflicting_final_results(ready):
    alternative = [PARENT, dict(CHILD, issueId="103", issueKey="SYNT-3")]
    assert race(lambda: finish(ready), lambda: finish(ready, issues=alternative)) == [200, 409]
    assert sorted([finish(ready).status_code, finish(ready, issues=alternative).status_code]) == [200, 409]
    assert proof_count(ready) == 6


def test_parent_only_without_webhook(reserved):
    # The first reservation pins the content, even if Neo4j data later changes.
    t = reserved["companyId"]
    with get_driver().session() as session:
        session.run("MATCH (d:DraftTask {tenant_id:$t}) SET d.subtasks='[]'", t=t).consume()
    assert finish(reserved, issues=[PARENT]).status_code == 409
    seed(t, "2")
    second = dict(reserved, itemId=t+":item-2", publicationId=str(uuid4()),
                  expectedDraft=dict(reserved["expectedDraft"], jiraLabel=t+":draft-2", subtasks=[]))
    with get_driver().session() as session:
        session.run("MATCH (d:DraftTask {uid:$id}) SET d.subtasks='[]'", id=t+":draft-2").consume()
    assert put(second, "2").status_code == 200
    assert finish(second, "2", issues=[PARENT]).status_code == 200


def test_claims_survive_meeting_deletion(ready):
    t = ready["companyId"]
    assert finish(ready).status_code == 200
    meeting_notes.delete_source(AccessContext(t, ("PROJECT-1",)), "source-1")
    assert proof_count(ready) == 6
    seed(t)
    prepare_label(t)
    assert put(ready, publicationId=str(uuid4())).status_code == 409


def test_duplicate_jira_identity_cannot_complete_another_plan(ready):
    t = ready["companyId"]
    assert finish(ready).status_code == 200
    seed(t, "2")
    second = dict(ready, itemId=t+":item-2", publicationId=str(uuid4()),
                  expectedDraft=dict(ready["expectedDraft"], jiraLabel=t+":draft-2"))
    assert put(second, "2").status_code == 200
    assert put(second, "2", parentIssueId="110", parentIssueKey="SYNT-10").status_code == 200
    parent = dict(PARENT, issueId="110", issueKey="SYNT-10")
    assert finish(second, "2", issues=[parent, CHILD]).status_code == 409
    assert proof_count(ready) == 6
    child = dict(CHILD, issueId="111", issueKey="SYNT-11")
    assert finish(second, "2", issues=[parent, child]).status_code == 200


def test_finalization_rollback_on_revocation(ready, monkeypatch):
    generations = iter(["1", "1", "2"])
    monkeypatch.setattr(lifecycle, "revision", lambda _: next(generations))
    assert finish(ready).status_code == 403
    assert linked(ready)[1] == "reserved"
    assert proof_count(ready) == 0
