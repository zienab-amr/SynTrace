"""Test helper: /ask requests carry the backend's featureAuthorization (contract 1).

Tests written before the contract send only the older fields (allowedProjects, allowedSynTraceProjectIds,
allowedGitHubBindingIds...). `full_access` turns them into a featureAuthorization that grants every
source within those same scopes, so those tests keep checking what they checked before.
"""
from fastapi.testclient import TestClient

ALL_GRANTS = ["Assistant.Use", "Projects.Read", "Jira.Read", "GitHub.ReadActivity", "GitHub.ReadCode",
              "Documentation.ReadApproved", "Requirements.ReadApproved", "Meetings.ReadApproved"]


def full_access(body, grants=ALL_GRANTS, revision="rev-1"):
    jira = list(body.get("allowedProjects") or [])
    knowledge = list(body.get("allowedSynTraceProjectIds") or [])
    return {**body, "featureAuthorization": {
        "contractVersion": 1, "authorizationRevision": revision, "effectivePermissions": list(grants),
        "sourceScopes": {
            "jiraProjectKeys": jira, "meetingProjectIds": jira + knowledge,
            "documentationProjectIds": knowledge, "requirementsProjectIds": knowledge,
            "meetingKnowledgeProjectIds": knowledge, "gitHubProjectIds": knowledge,
            "gitHubBindingIds": list(body.get("allowedGitHubBindingIds") or []),
            "gitHubUserId": body.get("githubUserId") or body.get("gitHubUserId"),
            "gitHubLogin": body.get("githubLogin") or body.get("gitHubLogin")}}}


class AuthClient(TestClient):
    """A TestClient whose /ask requests get full_access unless they already carry featureAuthorization."""

    def post(self, url, *args, json=None, **kwargs):
        if url == "/ask" and isinstance(json, dict) and "featureAuthorization" not in json:
            json = full_access(json)
        return super().post(url, *args, json=json, **kwargs)
