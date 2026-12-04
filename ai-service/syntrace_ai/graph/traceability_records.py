"""Interpret backend-owned records after an authorized traceability read.

These models describe SQL response records, not a change-feed envelope. No
caller-facing endpoint accepts them as confirmation or writes them to Neo4j.
"""
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, Field


class RequirementRevision(BaseModel):
    requirementId: UUID
    evidenceId: UUID
    sourceVersion: int = Field(gt=0)

    def matches(self, current):
        return (self.requirementId, self.evidenceId, self.sourceVersion) == (
            current.requirementId, current.evidenceId, current.sourceVersion)


class GitHubConfirmation(RequirementRevision):
    linkId: str
    bindingId: str
    entityId: str
    kind: Literal["commit", "pull_request", "file"]
    confirmedGitHubSourceVersion: int
    currentGitHubSourceVersion: int
    state: str

    def visible_state(self, current, activity_bindings, code_bindings):
        allowed = code_bindings if self.kind == "file" else activity_bindings
        if self.bindingId not in allowed:
            return None
        if not self.matches(current) or self.confirmedGitHubSourceVersion != self.currentGitHubSourceVersion:
            return "needsReview"
        return self.state
