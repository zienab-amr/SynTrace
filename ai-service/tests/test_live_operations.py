"""Run only on a disposable Neo4j. No real model or backend required."""
import json
import os
from concurrent.futures import ThreadPoolExecutor
from unittest.mock import Mock
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient

from syntrace_ai.api import ai_service as api
from syntrace_ai.graph.query_engine import run_query
from syntrace_ai.meetings import meeting_notes as mn

pytestmark = pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1" or not os.getenv("NEO4J_URI"),
                                reason="requires lab Neo4j")


def key(stage="apply"):
    return uuid4().hex + "-" + stage


@pytest.fixture
def room(monkeypatch):
    from types import SimpleNamespace
    r = SimpleNamespace(tenant="qa-" + uuid4().hex, sid="room-" + uuid4().hex,
                        project=str(uuid4()), meeting=str(uuid4()), jobs=[], client=TestClient(api.app))
    r.path = "/live-sessions/" + r.sid
    r.scope = dict(companyId=r.tenant, allowedProjects=[r.project])
    r.model = Mock(return_value=json.dumps(dict(suggestions=[], answer="yes")))
    r.headers = {"X-Internal-Api-Key": "test"}
    monkeypatch.setenv("AI_API_KEY", "test")
    monkeypatch.setenv("KNOWLEDGE_API_URL", "http://backend:8080")
    monkeypatch.setattr(api.lifecycle, "revision", lambda _: "active")
    monkeypatch.setattr(mn, "_enqueue", lambda *args: r.jobs.append(args))
    factory = mn.live_sessions

    def service():
        live = factory(llm=r.model)
        live.history = live.open_questions = live.facts = lambda *args, **kwargs: []
        return live

    monkeypatch.setattr(mn, "live_sessions", service)

    def send(action, op, **body):
        start = action == "start"
        if start:
            body.setdefault("projectKey", r.project)
        headers = dict(r.headers)
        if op:
            headers["X-Meeting-Operation-Id"] = op
        return r.client.request("PUT" if start else "POST", r.path if start else r.path + "/" + action,
                                headers=headers, json={**r.scope, **body})

    def read(op=None, **scope):
        return r.client.get(r.path + ("/operations/" + op if op else ""),
                            headers=r.headers, params={**r.scope, **scope})

    r.send, r.read = send, read
    try:
        yield r
    finally:
        run_query("MATCH (n {tenant_id:$t}) DETACH DELETE n", t=r.tenant)


def test_replay_scope_and_changed_payload(room):
    r = room
    start, op = key("start"), key()
    first = r.send("start", start)
    assert first.status_code == 200
    assert r.read(start).json()["result"] == first.json()
    assert r.send("start", start, title="changed").status_code == 409
    args = dict(transcript="Sam: hello", question="Ready?")
    actual = r.send("assist", op, **args)
    assert actual.json()["answer"]["text"] == "yes"
    assert r.send("assist", op, **args).json() == actual.json()
    assert r.model.call_count == 1
    assert r.send("assist", op, question="changed").status_code == 409
    assert r.send("wrap-up", op, transcript="abc").status_code == 409
    assert r.read(op).json() == dict(operationId=op, sessionId=r.sid, companyId=r.tenant, projectKey=r.project,
                                     action="assist", status="completed", result=actual.json())
    assert r.read(op, companyId="foreign").status_code == 404
    assert r.read(op, allowedProjects="OTHER").status_code == 404
    assert r.read(key()).status_code == 404
    assert r.client.get(r.path + "/operations/" + op, params=r.scope).status_code == 401
    assert r.client.delete(r.path, params=r.scope, headers=r.headers).status_code == 204
    assert r.read(op).status_code == 404


def test_concurrent_end_creates_one_job(room):
    r = room
    assert r.send("start", key("start")).status_code == 200
    op = key()
    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(lambda _: r.send("end", op, transcript="Sam: Please add a login."), range(2)))
    assert [v.status_code for v in results] == [200, 200]
    assert results[0].json() == results[1].json()
    assert r.read(op).json()["result"]["sourceId"] == "live-" + r.sid
    assert len(r.jobs) == 1


def test_paged_requires_negotiation(room):
    r = room
    assert r.send("start", None).status_code == 200
    assert r.send("start", key("start"), transcriptMode="paged-v1").status_code == 409
    assert r.send("assist", key(), transcriptRef=reference(r)).status_code in (400, 409, 422)
    assert r.send("assist", None, transcript="Sam: hello").status_code == 200


def reference(r, after=0, through=17):
    return dict(mode="paged-v1", meetingId=r.meeting, afterSequence=after, throughSequence=through)


@pytest.fixture
def paged(room, monkeypatch):
    r = room
    r.pages = []
    r.damage = lambda data: None

    def get(_, url, *, headers, params, **kw):
        assert url == "http://backend:8080/api/internal/meetings/" + r.meeting + "/analysis/transcript"
        assert headers["X-Internal-Api-Key"] == "test" and not kw["allow_redirects"]
        assert params["sessionId"] == r.sid
        op = headers["X-Meeting-Operation-Id"]
        after = params["after"]
        r.pages.append((op, after))
        end = min(after + params["take"], r.ref["throughSequence"])
        data = dict(meetingId=r.meeting, sessionId=r.sid, operationId=op,
                    fromAfterSequence=r.ref["afterSequence"], throughSequence=r.ref["throughSequence"],
                    nextAfter=end, hasMore=end < r.ref["throughSequence"],
                    items=[dict(segmentId=str(uuid4()), sequenceNumber=i, participantId=str(uuid4()),
                                displayName="Sam", startOffsetMs=i, endOffsetMs=i+1,
                                text=f"Evidence on row {i}. " + "x"*500, language="en")
                           for i in range(after+1, end+1)])
        if after:
            r.damage(data)
        response = Mock(status_code=200, content=json.dumps(data).encode())
        response.json.return_value = data
        return response

    monkeypatch.setattr("requests.Session.get", get)
    r.ref = reference(r)
    start = r.send("start", key("start"), transcriptMode="paged-v1")
    assert start.status_code == 200
    r.start = start.json()
    return r


def test_pages_replay_question_dismiss_wrap_and_end(paged):
    r = paged
    assert r.start["transcriptMode"] == "paged-v1"
    assert r.send("assist", None, transcriptRef=r.ref).status_code >= 400
    assert r.send("assist", key(), transcript="inline").status_code >= 400
    op = key()
    row = dict(kind="risk", text="Check the last row", quote="Evidence on row 17.")
    r.model.return_value = json.dumps(dict(suggestions=[row], answer="yes", answer_quote=row["quote"]))
    result = r.send("assist", op, transcriptRef=r.ref)
    assert result.json()["processedThroughSequence"] == 17
    assert r.pages == [(op, 0), (op, 16)]
    assert r.model.call_count >= 2
    suggestion, = result.json()["suggestions"]
    assert suggestion["lines"] == [17]
    assert r.send("assist", op, transcriptRef=r.ref).json() == result.json()
    assert len(r.pages) == 2
    ask = r.send("assist", key(), transcriptRef=r.ref, question="What happened?")
    assert ask.json()["answer"]["lines"] == [17]
    assert r.send("assist", key(), transcriptRef=r.ref, dismiss=[suggestion["id"]]).status_code == 200
    assert r.read().json()["suggestions"][0]["done"]
    assert r.send("wrap-up", key(), transcriptRef=r.ref).json()["processedThroughSequence"] == 17
    r.ref = reference(r, 17, 18)
    assert r.send("assist", key(), transcriptRef=r.ref).json()["processedThroughSequence"] == 18
    r.ref = reference(r, 0, 18)
    end = r.send("end", key(), transcriptRef=r.ref)
    assert end.json()["transcriptThroughSequence"] == 18 and len(r.jobs) == 1


@pytest.mark.parametrize("field,bad", [("sessionId", "other"), ("operationId", "other"), ("meetingId", str(uuid4())),
                                       ("nextAfter", 16), ("throughSequence", 18), ("fromAfterSequence", 1),
                                       ("hasMore", True), ("items", [])])
def test_invalid_second_page_never_advances(paged, field, bad):
    r = paged
    r.damage = lambda page: page.update({field: bad})
    op = key()
    assert r.send("assist", op, transcriptRef=r.ref).status_code >= 400
    assert r.read().json()["processedThroughSequence"] == 0
    failure = r.read(op).json()
    assert failure["status"] == "failed" and failure["safeToRetry"] is True


def test_partial_model_failure_rolls_back(paged):
    r = paged
    r.model.side_effect = ['{"suggestions":[]}', "malformed"]
    op = key()
    assert r.send("assist", op, transcriptRef=r.ref).status_code >= 400
    assert r.read().json()["processedThroughSequence"] == 0
    assert r.read(op).json()["safeToRetry"] is True
    r.model.side_effect = None
    assert r.send("assist", key(), transcriptRef=r.ref).json()["processedThroughSequence"] == 17


def test_lost_commit_ack_is_not_marked_safe(room, monkeypatch):
    from neo4j import Transaction
    r = room
    assert r.send("start", key("start")).status_code == 200
    op = key()
    commit = Transaction.commit

    def lose_response(tx):
        commit(tx)
        raise OSError("simulated lost acknowledgement")

    with monkeypatch.context() as ctx:
        ctx.setattr(Transaction, "commit", lose_response)
        assert r.send("assist", op, question="Ready?").status_code == 503
    saved = r.read(op).json()
    assert saved["status"] == "completed" and "safeToRetry" not in saved
    assert r.send("assist", op, question="Ready?").json() == saved["result"]
    assert r.model.call_count == 1


def test_lifecycle_change_hides_results(room, monkeypatch):
    r = room
    op = key("start")
    assert r.send("start", op).status_code == 200
    monkeypatch.setattr(api.lifecycle, "revision", lambda _: "restored")
    assert r.read(op).status_code == 404
    assert r.send("start", op).status_code == 404


def test_paged_authorization_and_binding(paged, monkeypatch):
    r = paged
    assert r.send("assist", key(), transcriptRef=r.ref, allowedProjects=["OTHER"]).status_code == 404
    assert not r.pages
    assert r.send("assist", key(), transcriptRef=r.ref).status_code == 200
    r.pages.clear()
    for ref in (reference(r, 16, 18), dict(reference(r, 17, 18), meetingId=str(uuid4()))):
        assert r.send("assist", key(), transcriptRef=ref).status_code == 409
    assert not r.pages
    monkeypatch.setenv("KNOWLEDGE_API_URL", "https://example.invalid")
    assert r.send("assist", key(), transcriptRef=reference(r, 17, 18)).status_code == 503
    assert not r.pages
    assert r.read().json()["processedThroughSequence"] == 17


def test_evidence_repair_cannot_change_a_number():
    from syntrace_ai.meetings.session import check
    row = dict(kind="risk", text="Check proposed duration", quote="Target duration is 17 days.")
    assert check([row], "Sam: Target duration is 1 days.", {}, set()) == []


def test_concurrent_distinct_writers_preserve_both_suggestions(room):
    r = room
    assert r.send("start", key("start")).status_code == 200

    def reply(prompt):
        term = "delivery" if "delivery plan today" in prompt else "payment"
        return json.dumps({"suggestions": [dict(kind="risk", text="Check " + term,
                                                quote=f"Discuss the {term} plan today")]})

    r.model.side_effect = reply

    def send(term):
        return r.send("assist", key(), transcript=f"Sam: Discuss the {term} plan today")

    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(send, ["delivery", "payment"]))
    assert all(v.status_code == 200 for v in results)
    assert {s["text"] for s in r.read().json()["suggestions"]} == {"Check delivery", "Check payment"}


def test_empty_sealed_range_has_no_source(paged):
    r = paged
    r.ref = reference(r, 0, 0)
    result = r.send("end", key(), transcriptRef=r.ref).json()
    assert result["status"] == "ended" and result["sourceId"] is None
    assert result["transcriptThroughSequence"] == 0 and not r.jobs
    assert not r.model.called


def test_failed_end_leaves_no_source_and_no_cursor(paged, monkeypatch):
    r = paged
    op = key()
    with monkeypatch.context() as ctx:
        ctx.setattr(mn, "MAX_PAGED_CHARS", 100)
        assert r.send("end", op, transcriptRef=r.ref).status_code == 413
    assert r.read(op).json()["safeToRetry"] is True
    assert r.read().json()["status"] == "live"
    assert not r.jobs
    assert not run_query("MATCH (s:Source {tenant_id:$t}) RETURN s.uid", t=r.tenant)
    assert r.send("end", key(), transcriptRef=r.ref).json()["status"] == "ended"
    assert len(r.jobs) == 1


def test_replay_returns_current_header_without_changing_saved_result(room):
    r = room
    r.send("start", key("start"))
    op = key()
    r.headers["X-Correlation-Id"] = "original"
    first = r.send("assist", op, question="Ready?").json()
    r.headers["X-Correlation-Id"] = "retry"
    assert r.send("assist", op, question="Ready?").json() == dict(first, correlationId="retry")
    assert r.read(op).json()["result"] == first
    assert first["correlationId"] == "original" and r.model.call_count == 1


def test_long_sealed_transcript_survives_restart_and_keeps_evidence(paged, monkeypatch):
    r = paged
    r.ref = reference(r, 0, 301)
    op = key()
    response = r.send("end", op, transcriptRef=r.ref, captureIncomplete=True)
    assert response.status_code == 200, response.text
    assert response.json()["transcriptThroughSequence"] == 301
    assert len(r.pages) == 19
    assert r.send("end", op, transcriptRef=r.ref, captureIncomplete=True).json() == response.json()
    assert len(r.pages) == 19 and len(r.jobs) == 1
    uid, job = r.jobs.pop()
    row, = run_query("MATCH (s:Source {tenant_id:$t}) RETURN s.text AS text, s.segment_ids AS ids, "
                     "s.capture_incomplete AS gap", t=r.tenant)
    assert len(row["text"]) > 150000 and len(set(row["ids"])) == 301 and row["gap"]
    mn.resume_processing()
    assert r.jobs.count((uid, job)) == 1
    monkeypatch.setattr(mn, "part_chars", lambda: 400000)
    prompts = []

    def model(prompt):
        prompts.append(prompt)
        return json.dumps({"items": [
            dict(type="decision", text=f"Decision {i}", evidence=f"Evidence on row {i}.")
            for i in (1, 301) if f"Evidence on row {i}." in prompt]})

    monkeypatch.setattr(mn, "suggest_links", lambda *args: None)
    monkeypatch.setattr(mn.requirement_writer, "write", lambda *args: None)
    from syntrace_ai.meetings import meeting_agent
    monkeypatch.setattr(meeting_agent, "analyze", lambda *args: ({}, None))
    mn.process_job(uid, job, llm=model)
    assert len(prompts) == 2
    stored = run_query("MATCH (s:Source {uid:$u})-[:HAS_ITEM]->(i) RETURN s.status AS status, "
                       "i.lines AS lines ORDER BY i.lines", u=uid)
    assert [x["lines"] for x in stored] == [[1], [301]]
    assert all(x["status"] == mn.PENDING for x in stored)
