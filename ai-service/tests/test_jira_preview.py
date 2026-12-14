import json
import os
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

from feature_auth import full_access
from syntrace_ai.api import ai_service as api


def request(operations, targets=None):
    auth = full_access({"allowedProjects": ["IS"]})["featureAuthorization"]
    return {"companyId": "lab", "employeeId": "reviewer", "instruction": "Prepare a preview",
            "featureAuthorization": auth,
            "writeScope": {"projectKey": "IS", "operations": operations, "targets": targets or {}}}


def post(body, output, token="test"):
    with patch.dict(os.environ, AI_API_KEY="test"), patch.object(api.lifecycle, "revision", return_value="v1"), \
            patch.object(api.jira_preview.answer_generator, "_complete", return_value=json.dumps(output)) as generate:
        response = TestClient(api.app).post("/internal/jira/preview", json=body, headers={"X-Internal-Api-Key": token})
        return response, generate


@pytest.mark.parametrize("action", [
    {"operation": "create", "workType": "Task", "summary": "Login", "subtasks": ["Test login"]},
    {"operation": "edit", "issueKey": "IS-1", "description": "Updated acceptance criteria"},
    {"operation": "assign", "issueKey": "IS-1", "assignee": "Fatma"},
    {"operation": "comment", "issueKey": "IS-1", "body": "Ready for review"},
    {"operation": "transition", "issueKey": "IS-1", "status": "In Review"},
    {"operation": "delete", "issueKey": "IS-1"},
])
def test_six_preview_operations(action):
    op = action["operation"]
    res, _ = post(request([op], {"IS-1": [op]}), {"actions": [action]})
    assert res.status_code == 200, res.text
    assert res.json()["status"] == "preview"
    for key, value in action.items():
        assert res.json()["actions"][0][key] == value


def test_revise_and_clarify():
    body = request(["create"])
    body["previous"] = {"actions": [{"operation": "create", "summary": "Login"}]}
    body["instruction"] = "قسّمها لمهمتين"
    res, generate = post(body, {"clarification": "إيه الجزء التاني المطلوب؟"})
    assert res.json()["status"] == "clarification"
    assert "Login" in generate.call_args.args[0]
    actions = [{"operation": "create", "summary": s} for s in ("API", "UI")]
    assert len(post(body, {"actions": actions})[0].json()["actions"]) == 2


def test_rejects_unauthorized_scope_before_inference_and_output_after_inference():
    body = request(["comment"], {"IS-1": ["comment"]})
    for key in ("OTHER-1", "IS-2"):
        assert post(body, {"actions": [{"operation": "comment", "issueKey": key, "body": "message"}]})[0].status_code == 403
    assert post(body, {"actions": [{"operation": "delete", "issueKey": "IS-1"}]})[0].status_code == 403
    body["previous"] = {"actions": [{"operation": "delete", "issueKey": "IS-1"}]}
    response, generate = post(body, {})
    assert response.status_code == 403
    generate.assert_not_called()
    body.pop("previous")
    body["featureAuthorization"]["effectivePermissions"].remove("Jira.Read")
    response, generate = post(body, {})
    assert response.status_code == 403
    generate.assert_not_called()


def test_invalid_key_and_invalid_provider_payload():
    response, generate = post(request(["create"]), {}, token="wrong")
    assert response.status_code in (401, 403)
    generate.assert_not_called()
    for output in ({"actions": []}, {"actions": [{"operation": "create", "summary": "x", "companyId": "other"}]},
                   {"actions": [{"operation": "create", "summary": "x"}] * 21}):
        response, _ = post(request(["create"]), output)
        assert response.status_code == 503


COMMENT = {"operation": "comment", "issueKey": "IS-1", "body": "Ready for review"}


@pytest.mark.parametrize("total", [19, 20, 21])
def test_batch_counts_parent_and_children(total):
    body = request(["create", "comment"], {"IS-1": ["comment"]})
    body["instruction"] = "اعمل تاسك لتسجيل الدخول ومعاها subtasks وضيف تعليق على IS-1"
    actions = [{"operation": "create", "summary": "Login", "workType": "Task",
                "description": "Support login", "acceptance": ["Sign in"],
                "subtasks": [f"Step {n}" for n in range(total - 2)]}, COMMENT]
    response, _ = post(body, {"actions": actions})
    assert response.status_code == (200 if total <= 20 else 503)
    assert response.json().get("actions") == (actions if total <= 20 else None)


@pytest.mark.parametrize("change,code", [
    ({"projectKey": "OTHER"}, 403), ({"operations": ["Comment"]}, 422),
    ({"operations": ["publish"]}, 422), ({"targets": {"is-1": ["comment"]}}, 422),
    ({"targets": {"OTHER-1": ["comment"]}}, 403), ({"targets": {}}, 403),
    ({"targets": {"IS-1": ["edit"]}}, 403), ({"operations": ["edit"]}, 403),
])
def test_scope_contract(change, code):
    body = request(["comment"], {"IS-1": ["comment"]})
    body["writeScope"].update(change)
    response, _ = post(body, {"actions": [COMMENT]})
    assert response.status_code == code and "actions" not in response.json()


@pytest.mark.parametrize("field", ["companyId", "employeeId", "instruction"])
def test_blank_server_fields(field):
    body = request(["create"])
    body[field] = "  "
    response, generate = post(body, {"actions": [{"operation": "create", "summary": "X"}]})
    assert response.status_code == 422
    generate.assert_not_called()


@pytest.mark.parametrize("reply", [
    {"actions": [{"operation": "edit", "issueKey": "IS-1"}]},
    {"actions": [COMMENT, dict(COMMENT, body="a\x00b")]},
    {"actions": [dict(COMMENT, body="😀" * 2001)]},
    {"clarification": "Which?", "actions": [COMMENT]},
])
def test_invalid_output_never_returns_partial_plan(reply):
    response, _ = post(request(["comment", "edit"], {"IS-1": ["comment", "edit"]}), reply)
    assert response.status_code == 503 and "actions" not in response.json()


@pytest.mark.parametrize("change", [
    {"contractVersion": 2}, {"authorizationRevision": " "}, {"sourceScopes": {}},
    {"effectivePermissions": ["Jira.Read"]},
])
def test_invalid_authority_before_model(change):
    body = request(["create"])
    body["featureAuthorization"].update(change)
    response, generate = post(body, {})
    assert response.status_code == 403
    generate.assert_not_called()


def test_duplicate_json_members_are_not_silently_overwritten():
    body = request(["comment"], {"IS-1": ["comment"]})
    with patch.dict(os.environ, AI_API_KEY="test"), patch.object(api.lifecycle, "revision", return_value="v1"), \
            patch.object(api.jira_preview.answer_generator, "_complete",
                         return_value='{"actions":[],"actions":[' + json.dumps(COMMENT) + ']}'):
        response = TestClient(api.app).post("/internal/jira/preview", json=body, headers={"X-Internal-Api-Key": "test"})
    assert response.status_code == 503


def test_key_limit_matches_gateway():
    for size in (64, 65):
        key = "IS-" + "1" * (size - 3)
        body = request(["comment"], {key: ["comment"]})
        response, _ = post(body, {"actions": [dict(COMMENT, issueKey=key)]})
        assert response.status_code == (200 if size == 64 else 422)


@pytest.mark.parametrize("raw", [None, "not-json", '{"actions": ['])
def test_provider_failure(raw):
    with patch.dict(os.environ, AI_API_KEY="test"), patch.object(api.lifecycle, "revision", return_value="v1"), \
            patch.object(api.jira_preview.answer_generator, "_complete", return_value=raw):
        response = TestClient(api.app).post("/internal/jira/preview", json=request(["create"]),
                                            headers={"X-Internal-Api-Key": "test"})
    assert response.status_code == 503
