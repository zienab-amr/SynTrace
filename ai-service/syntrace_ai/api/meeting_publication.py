"""Internal v1 wire contract for MeetingGateway. No Jira calls or storage here."""
import json
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Header, HTTPException, Path
from pydantic import BaseModel, ConfigDict, Field, model_validator
from pydantic.alias_generators import to_camel

Identifier = Annotated[str, Field(min_length=1, max_length=200, pattern=r"^[A-Za-z0-9_.:-]+$")]
Short = Annotated[str, Field(max_length=255, pattern=r"\S")]
NumericId = Annotated[str, Field(pattern=r"^[0-9]{1,64}$")]
RouteId = Annotated[str, Path(pattern=r"^[A-Za-z0-9_.:-]{1,200}$")]


class WireModel(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, extra="forbid", strict=True)


class Subtask(WireModel):
    ordinal: int = Field(ge=0, lt=50)
    title: Short
    tag: Short | None
    assignee: Short | None


class ExpectedDraft(WireModel):
    title: Short
    description: str | None = Field(max_length=4000)
    acceptance: list[Short] = Field(max_length=50)
    subtasks: list[Subtask] = Field(max_length=50)
    jira_label: str = Field(pattern=r"^\S{1,255}$")

    @model_validator(mode="after")
    def ordered(self):
        if any(child.ordinal != i for i, child in enumerate(self.subtasks)):
            raise ValueError("Subtasks must be in draft order")
        return self


class Identity(WireModel):
    contract_version: int = Field(ge=1, le=1)
    company_id: Short
    reviewer_id: Short
    project_key: Short
    item_id: Identifier
    publication_id: str = Field(pattern=r"^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$")
    approved_revision: int = Field(ge=0, le=2147483647)
    payload_fingerprint: str = Field(pattern=r"^[0-9A-Fa-f]{64}$")
    jira_project_id: NumericId
    jira_project_key: Short
    cloud_id: Short

    @model_validator(mode="after")
    def valid_identity(self):
        if not UUID(self.publication_id).int or self.item_id in (".", ".."):
            raise ValueError("Invalid publication identity")
        return self

    def check_issue_key(self, key):
        prefix = self.jira_project_key + "-"
        suffix = key[len(prefix):]
        if not key.startswith(prefix) or not suffix.isascii() or not suffix.isdigit():
            raise ValueError("Unexpected Jira issue key")


class Reservation(Identity):
    allowed_projects: list[Short] = Field(min_length=1, max_length=5000)
    expected_draft: ExpectedDraft
    parent_issue_id: NumericId | None
    parent_issue_key: str | None = Field(max_length=64)

    @model_validator(mode="after")
    def parent_pair(self):
        if (self.parent_issue_id is None) != (self.parent_issue_key is None):
            raise ValueError("Incomplete parent identity")
        if self.parent_issue_key is not None:
            self.check_issue_key(self.parent_issue_key)
        return self


class Issue(WireModel):
    step_index: int = Field(ge=0, le=50)
    issue_id: NumericId
    issue_key: str = Field(max_length=64)


class Completion(Identity):
    allowed_projects: list[Short] = Field(min_length=1, max_length=5000)
    issues: list[Issue] = Field(min_length=1, max_length=51)

    @model_validator(mode="after")
    def ordered_issues(self):
        ids, keys = set(), set()
        for index, issue in enumerate(self.issues):
            self.check_issue_key(issue.issue_key)
            if issue.step_index != index or issue.issue_id in ids or issue.issue_key in keys:
                raise ValueError("Expected distinct issues in publication order, parent first")
            ids.add(issue.issue_id)
            keys.add(issue.issue_key)
        return self


def publication_router(authorize, reserve, complete=None):
    """Mount only with durable handlers. They must return the committed identity."""
    router = APIRouter(prefix="/meetings/{source_id}/drafts/{draft_id}")

    def dispatch(source, draft, request, key, correlation, handler, state):
        authorize(key)
        if source in (".", "..") or draft in (".", ".."):
            raise HTTPException(422, "Invalid meeting or draft ID")
        if request.project_key not in request.allowed_projects:
            raise HTTPException(403, "Project is not accessible")
        expected = request.model_dump(by_alias=True, exclude={"allowed_projects", "expected_draft"})
        expected.update(sourceId=source, draftId=draft, state=state)
        # Never acknowledge a missing, malformed or unrelated transaction result.
        saved = handler(source, draft, request)
        if not isinstance(saved, dict) or json.dumps(saved, sort_keys=True) != json.dumps(expected, sort_keys=True):
            raise HTTPException(503, "Publication acknowledgement mismatch")
        return {**expected, "correlationId": correlation}

    @router.put("/publication-reservation")
    def put_reservation(source_id: RouteId, draft_id: RouteId, request: Reservation,
                        x_internal_api_key: str | None = Header(None),
                        x_correlation_id: str = Header(min_length=1, max_length=200)):
        return dispatch(source_id, draft_id, request, x_internal_api_key, x_correlation_id,
                        reserve, "reserved")

    if complete is None:
        return router

    @router.put("/publication-completion")
    def put_completion(source_id: RouteId, draft_id: RouteId, request: Completion,
                       x_internal_api_key: str | None = Header(None),
                       x_correlation_id: str = Header(min_length=1, max_length=200)):
        return dispatch(source_id, draft_id, request, x_internal_api_key, x_correlation_id,
                        complete, "completed")

    return router
