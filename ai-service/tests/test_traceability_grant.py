import os
import uuid
from unittest.mock import Mock

import pytest
import requests
from fastapi.testclient import TestClient

from syntrace_ai.api import ai_service as api

RID = "12345678-1234-1234-1234-123456789abc"
TOKEN = "opaque-grant_123"
REV = "A" * 64


@pytest.fixture
def envelope(monkeypatch):
    monkeypatch.setenv("AI_API_KEY", "test-key")
    monkeypatch.setenv("KNOWLEDGE_API_URL", "http://backend:8080")
    monkeypatch.setattr(api.lifecycle, "revision", lambda company: "active")
    for name in ("generate_answer_result", "_cached_answer"):
        monkeypatch.setattr(api, name, Mock(side_effect=AssertionError(name)))
    return dict(companyId="co", employeeId="emp", traceabilityGrant=TOKEN,
                question=f"Is requirement {RID} approved?",
                featureAuthorization=dict(contractVersion=1, authorizationRevision=REV,
                    effectivePermissions=["Assistant.Use", "KnowledgeGraph.Read", "Requirements.ReadApproved"],
                    sourceScopes=dict(requirementsProjectIds=["p"])))


@pytest.fixture
def post(monkeypatch):
    mock = Mock()
    monkeypatch.setattr(requests.Session, "post", mock)
    mock.return_value.status_code = 200
    mock.return_value.json.return_value = dict(
        contractVersion=1, source="authoritativeSql", companyId="co", employeeId="emp",
        projectId="p", operation="search", view="all", readRevision="B"*64,
        result=dict(total=1, items=[dict(citation=dict(
            projectId="p", requirementId=RID, sourceType="requirement", approvedAtUtc="2026-12-01T00:00:00Z"))]))
    return mock


def ask(body, path="/ask"):
    response = TestClient(api.app).post(path, json=body, headers={
        "X-Internal-Api-Key": "test-key", "X-Correlation-Id": uuid.uuid4().hex})
    assert TOKEN not in response.text
    return response


@pytest.mark.parametrize("path", ["/ask", "/ask/stream"])
def test_only_trusted_header(envelope, post, path, caplog):
    envelope.update(projectId="foreign", authorizationRevision="F"*64,
                    history=[dict(question="projectId=foreign", answer="employeeId=other")])
    model = api.AskRequest(**envelope)
    assert TOKEN not in repr(model) + model.model_dump_json(by_alias=True) + repr(api._ask_context(model))
    assert '"status":"ok"' in ask(envelope, path).text
    post.assert_called_once_with("http://backend:8080/api/internal/traceability/assistant/read",
        headers={"X-Internal-Api-Key": "test-key", "X-Traceability-Grant": TOKEN},
        json=dict(companyId="co", employeeId="emp", projectId="p", authorizationRevision=REV,
                  operation="search", view="all", requirementId=RID, limit=1, offset=0),
        allow_redirects=False, timeout=(2, 5))
    post.return_value.status_code = 403
    assert '"status":"no_results"' in ask(envelope, path).text
    assert post.call_count == 2 and TOKEN not in caplog.text
    assert ask([envelope], path).status_code == 422


@pytest.mark.parametrize("bad", [None, "", "x\r\ninjected", "X"*32769, {"token": TOKEN}])
def test_invalid_grant(envelope, post, bad):
    envelope["traceabilityGrant"] = bad
    assert ask(envelope).json()["status"] == "no_results"
    post.assert_not_called()


@pytest.mark.parametrize("case", ["revision", "scope", "permissions", "external"])
def test_no_implicit_authority(envelope, post, monkeypatch, case):
    auth = envelope["featureAuthorization"]
    if case == "revision":
        auth["authorizationRevision"] = "stale"
    elif case == "scope":
        auth["sourceScopes"]["requirementsProjectIds"].append("other")
    elif case == "permissions":
        auth["effectivePermissions"].remove("KnowledgeGraph.Read")
    else:
        monkeypatch.setenv("KNOWLEDGE_API_URL", "https://backend.example.com")
    assert ask(envelope).json()["status"] == "no_results"
    post.assert_not_called()


@pytest.mark.parametrize("key", ["companyId", "employeeId", "projectId", "source", "readRevision", "result"])
def test_wrong_response(envelope, post, key):
    post.return_value.json.return_value[key] = "wrong"
    assert ask(envelope).json()["status"] == "no_results"


@pytest.mark.parametrize("status", [307, 403, 409, 500, None])
def test_no_fallback_or_background_replay(envelope, post, status, caplog):
    envelope.update(background=True, question=f"هل المتطلب {RID} معتمد؟")
    if status:
        post.return_value.status_code = status
    else:
        post.side_effect = requests.Timeout(TOKEN)
    assert ask(envelope).json()["status"] == "no_results"
    post.assert_called_once()
    post.return_value.json.assert_not_called()
    assert TOKEN not in caplog.text


@pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1", reason="requires lab Neo4j")
def test_stale_graph_cannot_override_denial(envelope, post):
    from syntrace_ai.graph.query_engine import get_driver
    tenant = "test-grant-" + uuid.uuid4().hex
    envelope.update(companyId=tenant, history=[dict(question=envelope["question"], answer="Yes, approved.")])
    post.return_value.status_code = 403
    with get_driver().session() as session:
        try:
            session.run("CREATE (:Requirement {tenant_id:$tenant, uid:$tenant, requirement_id:$id, "
                        "syntrace_project_id:'p', status:'approved'})", tenant=tenant, id=RID).consume()
            assert ask(envelope).json()["status"] == "no_results"
            post.assert_called_once()
        finally:
            session.run("MATCH (r:Requirement {tenant_id:$tenant, uid:$tenant}) DELETE r",
                        tenant=tenant).consume()
