"""Transport tests. The storage double represents an already committed result."""
from unittest.mock import Mock

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from syntrace_ai.api.ai_service import _authorize
from syntrace_ai.api.meeting_publication import publication_router

ROOT = "/meetings/source-1/drafts/draft-1/publication-"
HEADERS = {"X-Internal-Api-Key": "test-only", "X-Correlation-Id": "attempt-1"}
IDENTITY = dict(contractVersion=1, companyId="tenant", reviewerId="reviewer",
                projectKey="project-1", itemId="item-1",
                publicationId="12345678-1234-4321-8123-123456789abc",
                approvedRevision=3, payloadFingerprint="A" * 64,
                jiraProjectId="10001", jiraProjectKey="SYNT", cloudId="cloud")
PARENT = dict(parentIssueId=None, parentIssueKey=None)
ISSUES = [dict(stepIndex=0, issueId="101", issueKey="SYNT-1"),
          dict(stepIndex=1, issueId="102", issueKey="SYNT-2")]


def body(action):
    data = dict(IDENTITY, allowedProjects=["project-1"])
    if action == "reservation":
        data.update(PARENT, expectedDraft=dict(title="Payment", description=None,
                    acceptance=["Card accepted"], jiraLabel="draft-1",
                    subtasks=[dict(ordinal=0, title="Form", tag=None, assignee=None)]))
    else:
        data.update(issues=[issue.copy() for issue in ISSUES])
    return data


def ack(state):
    return dict(IDENTITY, sourceId="source-1", draftId="draft-1", state=state,
                **(PARENT if state == "reserved" else dict(issues=ISSUES)))


@pytest.fixture
def transport(monkeypatch):
    monkeypatch.setenv("AI_API_KEY", "test-only")
    reserve, complete = Mock(return_value=ack("reserved")), Mock(return_value=ack("completed"))
    app = FastAPI()
    app.include_router(publication_router(_authorize, reserve, complete))
    with TestClient(app) as client:
        yield client, reserve, complete


@pytest.mark.parametrize("action,state", [("reservation", "reserved"), ("completion", "completed")])
def test_exact_put_contract(transport, action, state):
    client, reserve, complete = transport
    for attempt in ["first", "retry"]:
        response = client.put(ROOT + action, json=body(action),
                              headers={**HEADERS, "X-Correlation-Id": attempt})
        assert response.status_code == 200, response.text
        assert response.json() == dict(ack(state), correlationId=attempt)
    assert (reserve.call_count, complete.call_count) == ((2, 0) if state == "reserved" else (0, 2))
    assert client.post(ROOT + action, json=body(action), headers=HEADERS).status_code == 405


@pytest.mark.parametrize("action", ["reservation", "completion"])
@pytest.mark.parametrize("change,status", [
    ({"contractVersion": True}, 422), ({"contractVersion": 2}, 422),
    ({"approvedRevision": "3"}, 422), ({"approvedRevision": -1}, 422),
    ({"payloadFingerprint": "Z" * 64}, 422), ({"companyId": " "}, 422),
    ({"allowedProjects": ["SYNT"]}, 403), ({"publicationId": "00000000-0000-0000-0000-000000000000"}, 422),
    ({"sourceId": "different"}, 422),
])
def test_bad_envelope(transport, action, change, status):
    client, reserve, complete = transport
    assert client.put(ROOT + action, json={**body(action), **change}, headers=HEADERS).status_code == status
    reserve.assert_not_called()
    complete.assert_not_called()


@pytest.mark.parametrize("action", ["reservation", "completion"])
def test_headers(transport, action):
    client, reserve, complete = transport
    for key, status in [("X-Internal-Api-Key", 401), ("X-Correlation-Id", 422)]:
        headers = HEADERS.copy()
        del headers[key]
        assert client.put(ROOT + action, json=body(action), headers=headers).status_code == status
    reserve.assert_not_called()
    complete.assert_not_called()


def test_matching_parent_on_resume(transport):
    client, reserve, _ = transport
    parent = dict(parentIssueId="101", parentIssueKey="SYNT-1")
    reserve.return_value.update(parent)
    data = dict(body("reservation"), **parent)
    assert client.put(ROOT + "reservation", json=data, headers=HEADERS).status_code == 200
    for key in parent:
        assert client.put(ROOT + "reservation", json={**data, key: None}, headers=HEADERS).status_code == 422
    data["expectedDraft"]["subtasks"][0]["ordinal"] = 1
    assert client.put(ROOT + "reservation", json=data, headers=HEADERS).status_code == 422
    reserve.assert_called_once()


@pytest.mark.parametrize("issues", [[], ISSUES[::-1], ISSUES[1:],
    [ISSUES[0], dict(ISSUES[1], issueId="101")], [ISSUES[0], dict(ISSUES[1], issueKey="SYNT-1")],
    [dict(ISSUES[0], issueKey="OTHER-1")], [dict(ISSUES[0], stepIndex=False)], ISSUES * 26])
def test_invalid_steps(transport, issues):
    client, _, complete = transport
    data = dict(body("completion"), issues=issues)
    assert client.put(ROOT + "completion", json=data, headers=HEADERS).status_code == 422
    complete.assert_not_called()


@pytest.mark.parametrize("wrong", [None, {}, dict(ack("reserved"), projectKey="other"),
    dict(ack("reserved"), approvedRevision=4), dict(ack("reserved"), contractVersion=True),
    {k: v for k, v in ack("reserved").items() if k != "parentIssueId"}])
def test_never_acknowledge_wrong_result(transport, wrong):
    client, reserve, _ = transport
    reserve.return_value = wrong
    assert client.put(ROOT + "reservation", json=body("reservation"), headers=HEADERS).status_code == 503
