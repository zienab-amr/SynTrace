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
    start = r.send("start", key("start"), transcriptMode="paged-v1", startedBy="host")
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


def evidence(r, **grants):
    return dict(companyId=r.tenant, employeeId="host", projectId=r.project, scopeId="A"*64, **grants)


def test_room_traceability_grant_rotates_without_leaking_or_repeating_sql(room, monkeypatch):
    from syntrace_ai.assistant import traceability_client
    from syntrace_ai.meetings import live_evidence
    from test_traceability_lookup import evaluation
    r = room
    assert r.send("start", key("start"), startedBy="host").is_success
    item = evaluation()
    item["citation"]["projectId"] = r.project
    item["delivery"]["state"] = "blocked"
    lookup = Mock(return_value=traceability_client.Lookup("verified", evaluation=item))
    monkeypatch.setattr(traceability_client, "lookup", lookup)
    monkeypatch.setattr(live_evidence, "facts", lambda *args: [])
    scope = evidence(r, requirements=True, tracePermissions=["Assistant.Use", "Requirements.ReadApproved",
                     "KnowledgeGraph.Read"], traceabilityGrant="opaque-ticket", authorizationRevision="B"*64)
    r.model.return_value = json.dumps(dict(answer="Blocked", suggestions=[dict(
        kind="conflict", text="Check delivery", quote="Login is delivered.", ref="T1")]))
    op = key()
    args = dict(transcript="Guest: Login is delivered.", question="Requirement: Reset password",
                evidenceScope=scope)
    response = r.send("assist", op, **args)
    assert response.status_code == 200
    assert response.json()["suggestions"][0]["ref"]["type"] == "traceability"
    assert "Delivery is blocked" in r.model.call_args.args[0]
    assert "opaque-ticket" not in response.text + r.model.call_args.args[0] + r.read(op).text
    scope["traceabilityGrant"] = "replacement"
    assert r.send("assist", op, **args).json() == response.json()
    lookup.assert_called_once()


@pytest.mark.parametrize("field", ["employeeId", "companyId", "projectId"])
def test_wrong_evidence_identity_never_reaches_model(room, field):
    r = room
    assert r.send("start", key("start"), startedBy="host").is_success
    scope = evidence(r)
    scope[field] = "foreign"
    result = r.send("assist", key(), transcript="hello", evidenceScope=scope)
    assert result.status_code == 403
    r.model.assert_not_called()


def test_room_transcript_only_by_default(room, monkeypatch):
    r = room
    factory = mn.live_sessions
    reads = Mock(return_value=[])

    def service():
        live = factory()
        live.history = live.open_questions = live.facts = reads
        return live

    monkeypatch.setattr(mn, "live_sessions", service)
    assert r.send("start", key("start"), startedBy="host").is_success
    assert r.send("assist", key(), transcript="hello").is_success
    reads.assert_not_called()
    r.model.assert_called_once()


def test_room_mapped_jira_and_revocation(room, monkeypatch):
    from syntrace_ai.graph import semantic_search
    r = room
    assert r.send("start", key("start"), startedBy="host").is_success
    search = Mock(return_value=[dict(key="APP-1", summary="approved-only"),
                                dict(key="APP-2", summary="blocked", restricted=True),
                                dict(key="ELSE-1", summary="outside")])
    monkeypatch.setattr(semantic_search, "semantic_search", search)
    r.model.return_value = json.dumps(dict(suggestions=[
        dict(kind="conflict", text="private-finding", quote="ship now", ref="T1")]))
    op = key()
    args = dict(transcript="ship now", evidenceScope=evidence(r, jiraKey="APP"))
    response = r.send("assist", op, **args)
    assert response.is_success
    search.assert_called_once()
    assert search.call_args.args[1].allowed_projects == ("APP",)
    prompt = r.model.call_args.args[0]
    assert "approved-only" in prompt and "blocked" not in prompt and "outside" not in prompt
    assert response.json()["suggestions"][0]["ref"]["id"] == "APP-1"
    assert r.read().json()["evidenceScopeId"] == "A"*64
    revoked = dict(evidence(r), scopeId="B"*64)
    assert r.send("assist", op, transcript="ship now", evidenceScope=revoked).status_code == 409
    assert r.send("wrap-up", key(), transcript="ship now", evidenceScope=revoked).is_success
    assert "private-finding" not in r.model.call_args.args[0]
    assert not r.read().json()["suggestions"]
    assert r.read().json()["linesSeen"] == 1
    assert r.read(op).json()["result"]["evidenceScopeId"] == "A"*64
    search.assert_called_once()


@pytest.mark.parametrize("grant,expected", [("activity", "change-title"), ("code", "private-code"),
                                            ("documentation", "design-document"), ("requirements", "spec-only"),
                                            ("meetingNotes", "notes-only"), (None, None)])
def test_independent_room_sources(room, monkeypatch, grant, expected):
    from syntrace_ai.graph import embeddings
    from syntrace_ai.workers import knowledge_worker
    r = room
    assert r.send("start", key("start"), startedBy="host").is_success
    monkeypatch.setattr(embeddings, "embed_texts", lambda _: [[1.0]])
    backend = Mock()
    backend.published.return_value = {"evidence": [{"id": "ok", "decision": "Approved"}]}
    monkeypatch.setattr(knowledge_worker, "Backend", lambda: backend)
    run_query("""
        UNWIND [['Documentation','design-document'],['Requirements','spec-only'],
                ['MeetingNotes','notes-only']] AS item
        CREATE (s:KnowledgeSource {tenant_id:$t, syntrace_project_id:$p, source_id:item[0],
                kind:item[0], version:1})
        CREATE (s)-[:HAS_EVIDENCE]->(:KnowledgeEvidence {tenant_id:$t, evidence_id:'ok',
                text:item[1], embedding:[1.0]})
        CREATE (s)-[:HAS_EVIDENCE]->(:KnowledgeEvidence {tenant_id:$t, evidence_id:'old',
                text:'withdrawn-evidence', embedding:[1.0]})""", t=r.tenant, p=r.project)
    run_query("""
        CREATE (:PullRequest {tenant_id:$t, syntrace_project_id:$p, binding_id:'repo',
                uid:$t+'-pr', number:1, title:'change-title', embedding:[1.0]})
        WITH 1 AS seed
        UNWIND [[$p,'repo','private-code'],[$p,'deny','wrong-binding'],['else','repo','wrong-project']] AS row
        CREATE (:CodeChunk {tenant_id:$t, syntrace_project_id:row[0], binding_id:row[1],
                uid:$t+row[2], path:'example.py', start_line:1, text:row[2], embedding:[1.0]})
        """, t=r.tenant, p=r.project)
    scope = evidence(r, bindingIds=["repo"], **({grant: True} if grant else {}))
    assert r.send("assist", key(), transcript="ship now", evidenceScope=scope).is_success
    prompt = r.model.call_args.args[0]
    for text in ("change-title", "private-code", "design-document", "spec-only", "notes-only",
                 "withdrawn-evidence", "wrong-binding", "wrong-project"):
        assert (text in prompt) == (text == expected)
    assert not r.jobs


def test_scoped_pages_replay_and_private_end(paged, monkeypatch):
    from syntrace_ai.graph import semantic_search
    r = paged
    search = Mock(return_value=[dict(key="APP-7", summary="host-only")])
    monkeypatch.setattr(semantic_search, "semantic_search", search)
    r.model.return_value = json.dumps(dict(suggestions=[
        dict(kind="ask_client", text="Check the host-only option?", quote="Evidence on row 17.", ref="T1")]))
    scope = evidence(r, jiraKey="APP")
    op = key()
    args = dict(transcriptRef=r.ref, evidenceScope=scope)
    response = r.send("assist", op, **args)
    assert response.json()["suggestions"][0]["lines"] == [17]
    assert response.json()["evidenceScopeId"] == scope["scopeId"]
    calls = search.call_count
    assert calls and r.send("assist", op, **args).json() == response.json()
    assert search.call_count == calls
    assert not r.jobs
    end = r.send("end", key(), transcriptRef=r.ref)
    assert end.is_success and "host-only" not in end.text and len(r.jobs) == 1


def test_reject_invalid_scope_before_reading_pages(paged):
    r = paged
    for scope in (evidence(r, code="false"), evidence(r, jiraKey="APP,OTHER"), evidence(r, admin=True)):
        assert r.send("assist", key(), transcriptRef=r.ref, evidenceScope=scope).status_code == 422
    assert not r.pages
    r.model.assert_not_called()


def test_inline_invalid_reply_preserves_cursor_and_allows_retry(room):
    r = room
    assert r.send("start", key("start"), startedBy="host").is_success
    args = dict(transcript="Client: We need login.\n", evidenceScope=evidence(r))
    for bad in ("broken json", "{}", '{"suggestions":[null]}', '{"suggestions":{}}'):
        r.model.return_value = bad
        op = key()
        assert r.send("assist", op, **args).status_code == 503
        assert r.read(op).json()["safeToRetry"] is True
        assert r.read().json()["linesSeen"] == 0
    r.model.return_value = '{"suggestions":[]}'
    assert r.send("assist", key(), question="Which methods?", **args).status_code == 503
    assert r.read().json()["linesSeen"] == 0
    assert r.send("assist", key(), **args).json()["linesSeen"] == 2
    assert r.model.call_count == 6


def test_invalid_wrap_rolls_back_and_valid_empty_wrap_succeeds(paged):
    r = paged
    args = dict(transcriptRef=r.ref, evidenceScope=evidence(r))
    assert r.send("assist", key(), **args).is_success
    op = key()
    r.model.return_value = "broken json"
    assert r.send("wrap-up", op, **args).status_code == 503
    assert r.read(op).json()["safeToRetry"] is True
    assert r.read().json()["processedThroughSequence"] == 17
    r.model.return_value = '{"suggestions":[]}'
    assert r.send("wrap-up", key(), **args).json()["suggestions"] == []


def test_conflict_without_project_history_has_two_verified_lines(room):
    r = room
    assert r.send("start", key("start"), startedBy="host").is_success
    prior = "Set timeout to 10 minutes."
    later = "Set timeout to 30 minutes."
    row = dict(kind="conflict", text="Which timeout applies?", quote=later, earlier_quote=prior)
    r.model.return_value = json.dumps(dict(suggestions=[row]))
    args = dict(transcript=f"Client: {prior}\nClient: {later}", evidenceScope=evidence(r))
    op = key()
    result = r.send("assist", op, **args).json()
    suggestion, = result["suggestions"]
    assert suggestion["lines"] == [2]
    assert suggestion["ref"] == dict(type="transcript", id="L1", text=prior, where="Meeting line 1")
    assert r.send("assist", op, **args).json() == result
    assert r.model.call_count == 1
    assert not r.jobs
