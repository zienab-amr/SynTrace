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


class TestExecutionRecord(BaseModel):
    executionId: UUID
    testCaseId: UUID
    sequence: int = Field(gt=0)
    outcome: Literal["passed", "failed", "blocked"]
    evidenceType: Literal["manualReported"] = "manualReported"


class RequirementCase(RequirementRevision):
    testCaseId: UUID
    latestExecution: TestExecutionRecord | None = None

    def current_execution(self, current):
        execution = self.latestExecution
        if self.matches(current) and execution and execution.testCaseId == self.testCaseId:
            return execution
        return None


class DefectRecord(RequirementRevision):
    linkId: str
    issueKey: str
    defectState: str
    linkState: str
    retestState: str
    testExecutionId: UUID | None = None
    testCaseId: UUID | None = None

    def current_retest(self, current):
        if not self.matches(current) or self.linkState != "confirmed":
            return "needsReview"
        return self.retestState


ImpactReason = Literal["requirementRevisionChanged", "githubRevisionChanged",
                       "bothRevisionsChanged", "confirmationPairChanged"]


class ImpactCandidate(BaseModel):
    reason: ImpactReason


class DeliveryRecord(RequirementRevision):
    state: str
    evidenceFingerprint: str | None = None
    verificationType: Literal["manualReviewerAttestation"] = "manualReviewerAttestation"

    def current_state(self, current, current_fingerprint):
        if self.state == "restricted":
            return self.state
        if not self.matches(current):
            return "needsReview"
        if self.state == "acceptedByReviewer" and (
                not self.evidenceFingerprint or self.evidenceFingerprint != current_fingerprint):
            return "needsReview"
        return self.state
