import os
from uuid import UUID, uuid4
from unittest.mock import Mock

import pytest
from fastapi.testclient import TestClient

from syntrace_ai.api import ai_service as api
from syntrace_ai.assistant.traceability_client import lookup

REV = "A"*64


def item(n=1, evidence=11):
    return dict(requirement="Reset password", citation=dict(
        sourceType="requirement", projectId="p", requirementId=str(UUID(int=n)),
        evidenceId=str(UUID(int=evidence)), sourceVersion=1, approvedAtUtc="2026-12-01T00:00:00Z"))


def page(total=1, offset=0, evidence=11):
    return dict(offset=offset, limit=2, total=total, nextOffset=offset+2 if total>offset+2 else None,
                items=[item(i+1, evidence) for i in range(offset, min(offset+2,total))])


def evaluation(evidence=11):
    return dict(**item(evidence=evidence), coverage={}, impact={}, delivery=dict(state="needsReview"), evidence={})


@pytest.fixture
def body(monkeypatch):
    monkeypatch.setenv("AI_API_KEY", "test-key")
    monkeypatch.setenv("KNOWLEDGE_API_URL", "http://backend:8080")
    monkeypatch.setattr(api.lifecycle, "revision", lambda company: "active")
    for name in ("_cached_answer", "generate_answer_result"):
        monkeypatch.setattr(api, name, Mock(side_effect=AssertionError(name)))
    return dict(companyId="co", employeeId="emp", question="تتبع: Reset", traceabilityGrant="opaque",
                background=True, history=[dict(question="Reset", answer="OLD ANSWER")],
                featureAuthorization=dict(contractVersion=1, authorizationRevision=REV,
                    effectivePermissions=["Assistant.Use", "KnowledgeGraph.Read", "Requirements.ReadApproved"],
                    sourceScopes=dict(requirementsProjectIds=["p"])))


@pytest.fixture
def plan(monkeypatch):
    calls = []
    replies = []

    def send(url, *, json, **kwargs):
        calls.append(json)
        reply = replies.pop(0)
        if isinstance(reply, int):
            return Mock(status_code=reply)
        revision, result = reply
        data = {k:json[k] for k in ("companyId","employeeId","projectId","operation","view")}
        data.update(contractVersion=1, source="authoritativeSql", readRevision=revision, result=result)
        return Mock(status_code=200, **{"json.return_value":data})

    monkeypatch.setattr("requests.Session.post", staticmethod(send))
    return calls, replies


def ask(body):
    response = TestClient(api.app).post("/ask", json=body, headers={"X-Internal-Api-Key":"test-key"})
    assert response.status_code == 200
    assert "OLD ANSWER" not in response.text and "opaque" not in response.text
    return response.json()


@pytest.mark.parametrize("view", ["coverage", "delivery", "impact", "evidence", "all"])
def test_pinned_evaluation(plan, body, view):
    calls, replies = plan
    replies.extend([(REV,page()),(REV,evaluation())])
    result = lookup(api.AskRequest(**body), "reset", view=view)
    assert result.status == "verified" and result.evaluation == evaluation()
    assert calls[0]["search"] == "reset"
    assert calls[1]["view"] == view and calls[1]["operation"] == "evaluate"
    assert calls[1]["expectedReadRevision"] == REV
    assert calls[1]["expectedEvidenceId"] == item()["citation"]["evidenceId"]


def test_bounded_choices_reauthorize(plan, body):
    calls, replies = plan
    replies.extend([(REV,page(200)),(REV,page(200,2)),403])
    result = ask(body)
    assert len(result["choices"]) == 4 and len(calls) == 2
    assert calls[1]["offset"] == 2 and calls[1]["expectedReadRevision"] == REV
    body["question"] = result["choices"][0]
    assert ask(body)["status"] == "no_results"
    assert calls[2]["requirementId"] == item()["citation"]["requirementId"]


def test_projects(plan, body):
    calls, replies = plan
    body["featureAuthorization"]["sourceScopes"]["requirementsProjectIds"].append("q")
    assert len(ask(body)["choices"]) == 2 and not calls
    assert ask(dict(body, question="Traceability: [foreign] Reset"))["status"] == "no_results" and not calls
    replies.extend([(REV,page()),(REV,evaluation())])
    assert ask(dict(body, question="Traceability: [p] Reset"))["status"] == "ok"


def test_conflict_discards_previous_revision(plan,body):
    calls, replies = plan
    replies.extend([(REV,page()),409,("B"*64,page(evidence=22)),("B"*64,evaluation(22))])
    assert ask(body)["status"] == "ok"
    assert "expectedReadRevision" not in calls[2]
    assert calls[3]["expectedReadRevision"] == "B"*64
    assert calls[3]["expectedEvidenceId"] == str(UUID(int=22))


@pytest.mark.parametrize("responses", [
    [409,409], [403], [404], [(REV,page()),403], [(REV,page()),404],
    [(REV,page()),(REV,evaluation(22))], [(REV,page()),("B"*64,evaluation())],
    [(REV,page(3)),("B"*64,page(3,2))], [(REV,page(3)),409,(REV,page(0))],
    [(REV,page(0))], [(REV,dict(page(4),nextOffset=100))],
])
def test_never_use_partial_or_old_results(plan,body,responses):
    calls, replies = plan
    replies.extend(responses)
    assert ask(body)["status"] == "no_results"
    assert len(calls) == len(responses)


@pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1", reason="requires lab Neo4j")
def test_denied_after_search_with_stale_graph(plan,body):
    from syntrace_ai.graph.query_engine import get_driver
    tenant = "test-lookup-" + uuid4().hex
    body["companyId"] = tenant
    plan[1].extend([(REV,page()),403])
    with get_driver().session() as session:
        try:
            session.run("CREATE (:Requirement {tenant_id:$t, uid:$t, requirement_id:$id, "
                        "syntrace_project_id:'p', status:'approved'})", t=tenant, id=str(UUID(int=1))).consume()
            assert ask(body)["status"] == "no_results"
            assert len(plan[0]) == 2
        finally:
            session.run("MATCH (r:Requirement {tenant_id:$t,uid:$t}) DELETE r", t=tenant).consume()
