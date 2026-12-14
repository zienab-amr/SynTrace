"""Exercise the real chat router with deterministic evidence and no provider."""
import json
from unittest.mock import Mock
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient

from feature_auth import full_access
from syntrace_ai.api import ai_service as api
from syntrace_ai.assistant import answer_generator, cross_source, names
from syntrace_ai.graph import query_engine

EN = "Has code been written for the requirements agreed in the last meeting?"
AR = "المتطلبات اللي اتفقنا عليها في آخر اجتماع، اتكتب لها كود ولا لسه؟"
HINT = " (Meetings + Jira + GitHub)"


@pytest.fixture
def ask(monkeypatch):
    monkeypatch.setenv("AI_API_KEY", "test")
    monkeypatch.setattr(api.lifecycle, "revision", lambda company: "active")
    monkeypatch.setattr(names, "people", lambda ctx: [])
    monkeypatch.setattr(answer_generator, "_complete", Mock(side_effect=AssertionError("unexpected inference")))
    client = TestClient(api.app)

    def send(question, *, stream=False, projects=("IS", "OTHER"), history=None, **options):
        body = full_access(dict(companyId="lab", employeeId="u", question=question,
                                history=history or [], allowedProjects=list(projects),
                                permissions={"canReadApprovedMeetings": True}))
        body.update(options)
        cid = uuid4().hex
        res = client.post("/ask/stream" if stream else "/ask", json=body,
                          headers={"X-Internal-Api-Key": "test", "X-Correlation-Id": cid})
        assert res.status_code == 200, res.text
        if not stream:
            return res.json()
        frames = [frame.splitlines() for frame in res.text.strip().split("\n\n")]
        assert frames[0][0] == "event: started" and frames[-1][0] == "event: completed"
        payloads = [json.loads(lines[1][6:]) for lines in frames]
        assert all(p["correlationId"] == cid for p in payloads)
        assert "".join(p["text"] for p in payloads[1:-1]) == payloads[-1]["answer"]
        return payloads[-1]
    return send


@pytest.fixture
def graph(monkeypatch):
    query = Mock(return_value=[])
    monkeypatch.setattr(query_engine, "run_query", query)
    return query


@pytest.mark.parametrize("stream", [False, True])
@pytest.mark.parametrize("q", [EN, EN + HINT, AR + HINT, EN.rstrip("?") + HINT + "?"])
def test_clarify_then_use_only_the_selected_project(ask, graph, q, stream):
    first = ask(q, stream=stream)
    assert first["source"] == "clarification"
    assert first["answer"] == cross_source.project_prompt(q)
    graph.assert_not_called()
    second = ask("IS", stream=stream, history=[dict(question=q, answer=first["answer"])])
    assert second["source"] == "graph_query"
    assert graph.call_args.kwargs["project"] == "IS"


@pytest.mark.parametrize("stream", [False, True])
def test_scope_change_between_turns_never_opens_old_project(ask, graph, stream):
    q = EN + HINT
    answer = ask("IS", history=[dict(question=q, answer=cross_source.project_prompt(q))],
                 projects=("OTHER",), stream=stream)
    assert "outside" in answer["answer"]
    graph.assert_not_called()


@pytest.mark.parametrize("q", ["For project IS, " + EN + HINT, EN + HINT])
def test_scoped_implementation_uses_meeting_graph(ask, graph, q):
    result = ask(q, projects=("IS",))
    assert result["source"] == "graph_query"
    assert graph.call_args.kwargs["tenant"] == "lab"
    assert graph.call_args.kwargs["project"] == "IS"


def test_background_uses_same_router(ask, graph):
    assert ask(EN + HINT, background=True)["source"] == "clarification"
    graph.assert_not_called()


@pytest.mark.parametrize("q", ["Which GitHub commits are linked to the Login requirement?",
                               "Traceability (links): [p] Login", "هل تم اختبار متطلب تسجيل الدخول؟"])
def test_sql_questions_keep_their_authorized_route(ask, graph, q):
    assert ask(q)["source"] == "traceability"
    graph.assert_not_called()
