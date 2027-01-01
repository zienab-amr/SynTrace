"""
ai_service.py
HTTP service the backend calls for user questions. It must not be exposed to the internet.

  uvicorn ai_service:app --host 0.0.0.0 --port 8000

Tenant and allowed projects come from the backend, which takes them from the user's JWT.
Question and answer text are never logged, including when UNANSWERED_LOG_PATH is configured.
"""
import asyncio
import hashlib
import json
import re
import logging
import os
import secrets
import threading
import time
import uuid
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Annotated, Dict, List, Literal, Optional, Union

from dotenv import load_dotenv
from fastapi.exception_handlers import request_validation_exception_handler
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import SecretStr, field_validator
from syntrace_ai.assistant import traceability_client, traceability_chat
from fastapi import FastAPI, Header, HTTPException, Query, Response, Request
from pydantic import model_serializer, AliasChoices, BaseModel, ConfigDict, Field
from pydantic.alias_generators import to_camel

load_dotenv()

from syntrace_ai import lifecycle
from syntrace_ai.meetings import live_operations
from syntrace_ai.meetings.live_evidence import LiveEvidenceScope
from syntrace_ai.meetings.paged_transcript import TranscriptRef
from syntrace_ai.graph import read_api
from syntrace_ai.assistant import jira_preview
from syntrace_ai.assistant import cache_version
from syntrace_ai.assistant import cancel
from syntrace_ai.assistant import conversation
from syntrace_ai.assistant import names
from syntrace_ai.assistant.answer_generator import _is_arabic, generate_answer_result
from syntrace_ai.api.meeting_publication import publication_router
from syntrace_ai.graph.query_engine import AccessContext, run_query

log = logging.getLogger("syntrace.service")


def _resume_meetings():
    try:
        from syntrace_ai.meetings import meeting_notes
        resumed = meeting_notes.resume_processing()
        if resumed:
            log.info("resumed %d meeting sources left processing", resumed)
    except Exception as exc:   # Neo4j not up yet: the sources resume on the next start
        log.warning("could not resume meeting processing: %s", type(exc).__name__)


@asynccontextmanager
async def _lifespan(_app):
    if os.getenv("INTENT_WARMUP", "0") == "1":
        from syntrace_ai.assistant import intent

        started = time.monotonic()

        try:
            count = await asyncio.to_thread(intent.warmup)
            log.info(
                "Intent warmup completed: %d vectors in %.2fs",
                count,
                time.monotonic() - started
            )
        except Exception as exc:
            log.warning(
                "Intent warmup failed: %s",
                type(exc).__name__
            )

    threading.Thread(target=_resume_meetings, daemon=True).start()
    yield
    with _jobs_lock:   # background questions stop at their next step instead of holding the shutdown
        for correlation, job in _jobs.items():
            if not job.future.done():
                cancel.cancel(correlation)


app = FastAPI(title="SynTrace AI", docs_url=None, redoc_url=None, openapi_url=None, lifespan=_lifespan)


@app.exception_handler(RequestValidationError)
async def _validation_error(request, exc):
    # Validation errors can include the entire input, even before model creation.
    if request.url.path.rstrip("/") in {"/ask", "/ask/stream"}:
        return JSONResponse(status_code=422, content={"detail": "Invalid assistant request"})
    return await request_validation_exception_handler(request, exc)


class CamelModel(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, populate_by_name=True)


class AskRequest(CamelModel):
    traceability_grant: SecretStr | None = Field(default=None, exclude=True, repr=False)

    @field_validator("traceability_grant", mode="before")
    @classmethod
    def _valid_grant(cls, value):
        if isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9_-]{1,32768}", value):
            return value
        return None


    question: str = Field(min_length=1, max_length=2000)
    company_id: str = Field(min_length=1, max_length=200)
    employee_id: str = Field(min_length=1, max_length=200)
    # The signed-in user's name from the backend profile, for "who am I?".
    employee_display_name: Optional[str] = Field(default=None, max_length=300)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    # SynTrace project ids the backend allows (AiService:EnableSynTraceProjectScope): the only scope for
    # approved knowledge sources. Without them no knowledge source is searched.
    allowed_syntrace_project_ids: List[str] = Field(default_factory=list, max_length=5000,
                                                   alias="allowedSynTraceProjectIds")  # the backend's casing
    allowed_github_binding_ids: List[str] = Field(
        default_factory=list,
        max_length=5000,
        alias="allowedGitHubBindingIds",
    )
    github_user_id: Optional[Union[str, int]] = Field(
        default=None,
        validation_alias=AliasChoices(
            "githubUserId",
            "gitHubUserId",
            "github_user_id",
        ),
        serialization_alias="gitHubUserId",
    )
    github_login: Optional[str] = Field(default=None, max_length=256,
        validation_alias=AliasChoices("gitHubLogin", "githubLogin", "github_login"),
        serialization_alias="gitHubLogin")
    jira_account_id: Optional[str] = Field(default=None, max_length=200)
    # One chat in the app. Follow-up questions are read in the context of the same chat only.
    conversation_id: Optional[str] = Field(default=None, max_length=200)
    # The chat's last questions and answers, oldest first, when the backend keeps the chat history.
    # When the field is sent, even as [], it is the whole context: the service's own short memory is not
    # used (it could belong to another chat after a restart or a load balancer move).
    history: List["Turn"] = Field(default_factory=list, max_length=max(1, int(os.getenv("ASK_HISTORY_MAX_TURNS", str(conversation.KEPT_TURNS * 2)))))
    # The user edited an earlier question: how many of the chat's last questions to forget first,
    # counting the edited one. Only needed while the backend does not send history.
    edited_turns: int = Field(default=0, ge=0, le=50)
    # Messages the user sent before this one that have no answer yet, oldest first. They are answered
    # together with this one; the backend cancels their own requests with DELETE /ask/{correlationId}.
    added_to: List[str] = Field(default_factory=list, max_length=5)
    # Parts of earlier messages the user selected and replied to (Reply in the app), oldest first. Only
    # context for understanding the question: they come from the app, so they prove nothing about access;
    # what may be read is still decided by the company and projects above.
    quoted_excerpts: List[Annotated[str, Field(max_length=2000)]] = Field(default_factory=list, max_length=5)
    # A part of a meeting transcript the user pasted in the chat (the meeting is going on): it gets live
    # help for the project the chat named. Sent apart from the question, which stays short.
    transcript: Optional[str] = Field(default=None, max_length=400_000)
    meeting_date: Optional[str] = Field(default=None, max_length=40)
    # What this user may do with meetings, by the company's own permissions (the backend decides; no
    # role is hard-coded here). Anything not sent is not allowed.
    permissions: "Permissions" = Field(default_factory=lambda: Permissions())
    # The backend's versioned authorization (contract 1): the grants and a scope per source. Required:
    # without it, or with another version, nothing is read (fail closed).
    feature_authorization: Optional["FeatureAuthorization"] = None
    # The backend can take a late answer (SYNT-1227): a question still working after ASK_FOREGROUND_SECONDS
    # gets 202 {"status": "working"} and goes on in the background for up to ASK_BACKGROUND_SECONDS. The
    # backend then reads it with GET /ask/{correlationId}. A newer message in the same chat does not stop
    # it; only DELETE /ask/{correlationId} does. Without the flag nothing changes.
    background: bool = False


class Permissions(CamelModel):
    can_read_approved_meetings: bool = False   # answers may use approved meetings
    can_use_meeting_agent: bool = False        # meeting help from the chat (live help, wrap-up, end)
    can_approve_meeting: bool = False          # the backend checks it on review; sent for completeness
    can_publish_jira_tasks: bool = False       # the backend checks it when it creates tickets


ID_LIST = List[Annotated[str, Field(max_length=200)]]


class GitHubJiraProjectBinding(CamelModel):
    binding_id: str = Field(alias="bindingId", min_length=1, max_length=200)
    project_id: str = Field(alias="synTraceProjectId", min_length=1, max_length=200)
    jira_key: str = Field(alias="jiraProjectKey", min_length=1, max_length=200)


class SourceScopes(CamelModel):
    github_jira_project_bindings: Optional[List[GitHubJiraProjectBinding]] = Field(
        default=None, alias="gitHubJiraProjectBindings", max_length=5000)
    jira_project_keys: ID_LIST = Field(default_factory=list, max_length=5000)
    documentation_project_ids: ID_LIST = Field(default_factory=list, max_length=5000)
    requirements_project_ids: ID_LIST = Field(default_factory=list, max_length=5000)
    meeting_knowledge_project_ids: ID_LIST = Field(default_factory=list, max_length=5000)
    meeting_project_ids: ID_LIST = Field(default_factory=list, max_length=5000)
    github_project_ids: ID_LIST = Field(default_factory=list, max_length=5000,
                                        validation_alias=AliasChoices("gitHubProjectIds", "githubProjectIds"))
    github_binding_ids: ID_LIST = Field(default_factory=list, max_length=5000,
                                        validation_alias=AliasChoices("gitHubBindingIds", "githubBindingIds"))
    github_user_id: Optional[Union[str, int]] = Field(
        default=None, validation_alias=AliasChoices("gitHubUserId", "githubUserId"))
    github_login: Optional[str] = Field(default=None, max_length=256,
                                        validation_alias=AliasChoices("gitHubLogin", "githubLogin"))


class FeatureAuthorization(CamelModel):
    contract_version: int
    authorization_revision: str = Field(default="", max_length=500)
    effective_permissions: List[Annotated[str, Field(max_length=200)]] = Field(default_factory=list, max_length=1000)
    source_scopes: SourceScopes = Field(default_factory=SourceScopes)


class JiraPreviewRequest(CamelModel):
    company_id: str = Field(min_length=1, max_length=200)
    employee_id: str = Field(min_length=1, max_length=200)
    feature_authorization: FeatureAuthorization
    instruction: str = Field(min_length=1, max_length=2000)
    write_scope: jira_preview.WriteScope
    previous: jira_preview.Plan | None = None

    @field_validator("company_id", "employee_id")
    @classmethod
    def valid_identity(cls, value):
        if not value.strip():
            raise ValueError("Missing identity")
        return value


FEATURE_AUTHORIZATION_VERSION = 1


class Turn(CamelModel):
    question: str = Field(max_length=2000)
    answer: str = Field(default="", max_length=8000)


AskRequest.model_rebuild()


class Link(CamelModel):
    key: str
    url: str
    source_type: Optional[str] = None
    title: Optional[str] = None
    repository: Optional[str] = None
    commit_sha: Optional[str] = None
    file_path: Optional[str] = None
    start_line: Optional[int] = None
    end_line: Optional[int] = None
    source_updated_at: Optional[datetime] = None


    @model_serializer(mode="wrap")
    def omit_absent_metadata(self, handler):
        return {key: value for key, value in handler(self).items() if value is not None}


class AskResponse(CamelModel):
    status: str
    answer: str
    links: List[Link]
    correlation_id: str
    source: Optional[str] = None
    # When the assistant asked one question back (source "clarify"): up to four short answers the app can
    # show as buttons; tapping one sends its text as the next question in the same chat. Otherwise empty.
    choices: List[str] = Field(default_factory=list)


class AskMeetingResponse(AskResponse):
    # Only when the message was about a meeting in this chat: {sessionId, project, suggestions, ...} or
    # {needsProject: true, choices: [...]} when the agent asked which project. Other answers keep the
    # usual contract.
    meeting: Optional[Dict] = None


CACHE_SECONDS = int(os.getenv("ASK_CACHE_SECONDS", "3600"))
# Stop calling the model after this many seconds, so an answer comes back before the backend's own
# timeout (AiService:TimeoutSeconds) cuts the request. Keep it a few seconds below that timeout.
ASK_DEADLINE = float(os.getenv("ASK_DEADLINE_SECONDS", "75"))
TIME_UP_AR = "السؤال ده محتاج وقت أطول من المسموح. جرب تحدده أكتر، زي اسم المشروع أو الـ sprint أو رقم التذكرة."
TIME_UP_EN = "This question needs more time than allowed. Try narrowing it, for example with a project, sprint or ticket key."
CACHE_SIZE = 500
# Identical questions in one scope. The key holds the company's cache token, which the consumer
# changes on every Jira change, so a saved answer never outlives the data it was built from.
_answers = {}


def _cached_answer(question, ctx):
    from copy import deepcopy
    if isinstance(question, conversation.UnresolvedReference):
        return generate_answer_result(question, ctx)
    if CACHE_SECONDS <= 0 or ctx.syntrace_projects or ctx.allowed_github_binding_ids or ctx.require_fresh:
        return generate_answer_result(question, ctx)
    version = cache_version.token(ctx.tenant_id, run_query)
    if version is None:   # Neo4j can't say whether data changed, so don't trust saved answers
        return generate_answer_result(question, ctx)
    # Today's date is in the key because "overdue" and "this week" change at midnight.
    key = (ctx, lifecycle.current_revision(), version, datetime.now(timezone.utc).date(),
           " ".join(question.lower().split()))
    now = time.monotonic()
    cached = _answers.get(key)
    if cached and now - cached[0] < CACHE_SECONDS:
        return deepcopy(cached[1])
    result = generate_answer_result(question, ctx)
    cancel.check()   # a cancelled request's answer is not saved
    if result["status"] == "ok" and result.get("source") != "partial":
        def save():
            if len(_answers) >= CACHE_SIZE:
                _answers.pop(next(iter(_answers)))
            _answers[key] = (now, deepcopy(result))
        cancel.commit_if_current(save)
    return result


UNANSWERED = {"no_results", "not_found", "clarify", "search_unavailable"}


def _record_unanswered(question, company_id, status, correlation):
    """A write failure must never fail the answer."""
    path = os.getenv("UNANSWERED_LOG_PATH")
    if not path or status not in UNANSWERED:
        return
    entry = {"at": datetime.now(timezone.utc).isoformat(), "status": status, "correlation": correlation,
             "company": hashlib.sha256(company_id.encode()).hexdigest()[:12], "questionLength": len(question)}
    try:
        with open(path, "a", encoding="utf-8") as out:
            out.write(json.dumps(entry, ensure_ascii=False) + "\n")
    except OSError as exc:
        log.warning("could not record an unanswered question: %s", type(exc).__name__)


def _authorize(key):
    expected = os.getenv("AI_API_KEY")
    if not expected:   # never run open because of a missing setting
        raise HTTPException(503, "AI_API_KEY is not configured")
    if not key or not secrets.compare_digest(key.encode(), expected.encode()):
        raise HTTPException(401, "invalid API key")


def _ids(values, upper=False):
    return tuple(sorted({(v.strip().upper() if upper else v.strip()) for v in values or () if v and v.strip()}))


_REPLY_BLOCK = re.compile(r"\[\[JARVIS_REPLY_CONTEXT_V1\]\](.*?)\[\[/JARVIS_REPLY_CONTEXT_V1\]\]\s*"
                          r"(?:\[\[JARVIS_MESSAGE_V1\]\])?(.*)", re.S)


def _reply_block(question):
    """The web client puts the parts the user replied to inside the question:
    [[JARVIS_REPLY_CONTEXT_V1]][{"text": ...}, ...][[/JARVIS_REPLY_CONTEXT_V1]][[JARVIS_MESSAGE_V1]]message
    -> (message, [quoted texts]). The quotes then work like quotedExcerpts; anything else: (question, [])."""
    match = _REPLY_BLOCK.fullmatch(question.strip())
    if not match:
        return question, []
    import json
    try:
        parts = json.loads(match.group(1).strip() or "[]")
    except ValueError:
        parts = []
    quoted = [str(p.get("text") or "").strip()[:2000] for p in parts if isinstance(p, dict)] if isinstance(parts, list) else []
    return match.group(2).strip(), [q for q in quoted if q][-5:]


def _typed_keys(question, projects):
    """ "synt 1115", "synt1115" or "SYNT_1115" -> SYNT-1115, for the asker's own Jira projects only
    (a number of two digits or more, so "SYNT 2" is not read as a ticket)."""
    for project in sorted(projects, key=len, reverse=True):
        question = re.sub(rf"(?<![\w-])({re.escape(project)})(?:\s+|_)?(\d{{2,}})(?![\w-])",
                          lambda m: f"{m.group(1).upper()}-{m.group(2)}", question, flags=re.I)
    return question


def _assistant_grants(auth):
    if (auth is None or auth.contract_version != FEATURE_AUTHORIZATION_VERSION
            or not auth.authorization_revision.strip()):
        raise HTTPException(403, "featureAuthorization (contract 1) is required")
    grants = {p.strip() for p in auth.effective_permissions if p and p.strip()}
    if "Assistant.Use" not in grants:
        raise HTTPException(403, "Assistant.Use is not granted")
    return grants


def _ask_context(request):
    auth = request.feature_authorization
    grants = _assistant_grants(auth)
    scopes = auth.source_scopes

    def scope(permission, values, upper=False):
        return _ids(values, upper) if permission in grants else ()

    jira = scope("Jira.Read", scopes.jira_project_keys, upper=True)
    meetings = scope("Meetings.ReadApproved", scopes.meeting_project_ids, upper=True)
    documentation = scope("Documentation.ReadApproved", scopes.documentation_project_ids)
    requirements = scope("Requirements.ReadApproved", scopes.requirements_project_ids)
    meeting_knowledge = scope("Meetings.ReadApproved", scopes.meeting_knowledge_project_ids)
    activity, code = "GitHub.ReadActivity" in grants, "GitHub.ReadCode" in grants
    github = _ids(scopes.github_project_ids) if activity or code else ()
    bindings = _ids(scopes.github_binding_ids) if github else ()
    mappings = None
    if scopes.github_jira_project_bindings is not None:
        allowed_bindings, allowed_projects, allowed_keys = set(bindings), set(github), set(jira)
        mappings = tuple(sorted({
            (link.binding_id, link.project_id, link.jira_key.upper())
            for link in scopes.github_jira_project_bindings
            if activity and link.binding_id in allowed_bindings and link.project_id in allowed_projects
            and link.jira_key.upper() in allowed_keys
        }))
    github_id = scopes.github_user_id if scopes.github_user_id is not None else request.github_user_id
    return AccessContext(
        tenant_id=request.company_id,
        allowed_projects=jira,          # Jira only; meetings have their own scope (meeting_ctx uses it)
        meeting_projects=meetings,
        jira_account_id=request.jira_account_id if jira else None,
        syntrace_projects=tuple(sorted(set(documentation) | set(requirements) | set(meeting_knowledge))),
        documentation_projects=documentation,
        requirements_projects=requirements,
        meeting_knowledge_projects=meeting_knowledge,
        can_read_meetings=request.permissions.can_read_approved_meetings and bool(meetings),
        github_projects=github,
        allowed_github_binding_ids=bindings,
        github_jira_project_bindings=mappings,
        can_read_github_activity=activity,
        can_read_github_code=code,
        github_user_id=str(github_id) if github and github_id is not None else None,
        github_login=(scopes.github_login or request.github_login) if github else None,
        employee_id=request.employee_id,
        require_fresh=os.getenv("ASK_FRESH_READS", "1") != "0",
        authorization_revision=auth.authorization_revision.strip(),
        permission_fingerprint=tuple(sorted(request.permissions.model_dump().items())) + tuple(sorted(grants)),
    )


@app.post("/ask", response_model=Union[AskMeetingResponse, AskResponse], response_model_by_alias=True)
def ask(
    request: AskRequest,
    x_internal_api_key: Annotated[Optional[str], Header()] = None,
    x_correlation_id: Annotated[Optional[str], Header()] = None,
):
    arrived = time.monotonic()
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    if len(correlation) > 200:
        raise HTTPException(400, "bad correlation id")
    # A completed background result must never stand in for fresh authorization.
    if (request.background and traceability_client.approval_id(request) is None
            and not traceability_chat.matches(request)):
        return _ask_in_background(request, correlation, arrived)
    with _stream_lock:
        if correlation in _streams:
            raise HTTPException(409, "correlation id in use")
        if correlation in _foreground or correlation in _jobs:
            raise HTTPException(409, "correlation id in use")
        _foreground.add(correlation)
    try:
        return _guarded_answer(request, correlation, arrived=arrived)
    finally:
        with _stream_lock:
            _foreground.discard(correlation)


def _guarded_answer(request, correlation, deadline=None, background=False, expected=None, arrived=None):
    _ask_context(request)
    try:
        with lifecycle.operation(request.company_id, expected):
            if arrived is not None:
                deadline = (deadline or ASK_DEADLINE) - (time.monotonic() - arrived)
                if deadline <= 0:
                    raise HTTPException(504, "question expired in queue")
            return _answer(request, correlation, deadline, background)
    except lifecycle.Inactive:
        raise HTTPException(403, "organization is unavailable") from None
    except lifecycle.Unavailable:
        raise HTTPException(503, "organization lifecycle unavailable") from None


_streams = set()
_foreground = set()
_stream_lock = threading.RLock()


@app.post("/ask/stream")
async def stream_ask(request: AskRequest, x_internal_api_key: Optional[str] = Header(default=None),
                     x_correlation_id: str = Header(min_length=1, max_length=200)):
    from fastapi.responses import StreamingResponse
    from syntrace_ai.assistant import streaming
    import queue

    arrived = time.monotonic()
    _authorize(x_internal_api_key)
    _ask_context(request)
    cid = x_correlation_id
    scope = (request.company_id, request.employee_id, request.conversation_id) if request.conversation_id else None
    revision = await asyncio.to_thread(_check_organization, request.company_id)
    with _stream_lock:
        if cid in _streams or cid in _foreground or cid in _jobs:
            raise HTTPException(409, "correlation id in use")
        if len(_streams) >= BACKGROUND_WORKERS:
            raise HTTPException(429, "too many active streams")
        _streams.add(cid)
        registration = cancel.start(cid, scope=scope)
        cancel.finish(registration)
    events = queue.Queue(maxsize=32)
    closed = threading.Event()

    def put(kind, value):
        while not closed.is_set():
            try:
                events.put((kind, value), timeout=0.2)
                return
            except queue.Full:
                cancel.check_cancelled()
        raise cancel.Cancelled(cid)

    def produce():
        buffered = []
        size = 0
        def emit(part):
            nonlocal size
            cancel.check()
            size += len(part)
            if size > 100_000:
                raise ValueError("stream too long")
            buffered.append(part)
        token = streaming.sink.set(emit)
        try:
            response = _guarded_answer(request, cid, ASK_BACKGROUND_SECONDS, expected=revision, arrived=arrived)
            # Provider deltas are provisional until the complete guarded result succeeds.
            # No text reaches the event queue if generation or final validation fails.
            if buffered and "".join(buffered) != response.answer:
                raise ValueError("generation changed before delivery")
            payload = response.model_dump(mode="json", by_alias=True, exclude_none=True)
            cancel.check()
            # Templates and provider answers use the same final delivery path.
            for i in range(0, len(response.answer), 8000):
                cancel.check()
                put("delta", {"text": response.answer[i:i+8000]})
            put("completed", payload)
        except (Exception, cancel.TimeUp, cancel.Cancelled) as exc:
            if not closed.is_set():
                cancelled = isinstance(exc, cancel.Cancelled) or getattr(exc, "status_code", None) == 409
                put("cancelled" if cancelled or not cancel.current(cid, scope) else "error", {})
        finally:
            streaming.sink.reset(token)

    def frame(kind, data):
        payload = json.dumps({**data, "correlationId": cid}, ensure_ascii=False, separators=(",", ":"))
        return f"event: {kind}\ndata: {payload}\n\n"

    async def body():
        task = asyncio.create_task(asyncio.to_thread(produce))
        last_check = time.monotonic()
        try:
            yield frame("started", {})
            while True:
                try:
                    kind, data = await asyncio.to_thread(events.get, True, 0.4)
                except queue.Empty:
                    kind, data = None, {}
                if kind in ("delta", "completed") or time.monotonic() - last_check >= 2:
                    await asyncio.to_thread(_check_organization, request.company_id, revision)
                    last_check = time.monotonic()
                if kind != "error" and not cancel.current(cid, scope):
                    yield frame("cancelled", {})
                    return
                if kind:
                    yield frame(kind, data)
                    if kind in ("cancelled", "completed", "error"):
                        return
                elif task.done():
                    yield frame("error", {})
                    return
        except HTTPException:
            yield frame("error", {})
        finally:
            closed.set()
            cancel.cancel(cid)
            # Keep the slot until even a blocked provider has released its worker.
            def release(future):
                if not future.cancelled():
                    future.exception()
                with _stream_lock:
                    _streams.discard(cid)
            task.add_done_callback(release)
    return StreamingResponse(body(), media_type="text/event-stream",
                             headers={"Cache-Control": "no-store", "X-Accel-Buffering": "no"})


@app.post("/internal/jira/preview")
def preview_jira(request: JiraPreviewRequest, x_internal_api_key: Optional[str] = Header(default=None)):
    _authorize(x_internal_api_key)
    auth = request.feature_authorization
    grants = _assistant_grants(auth)
    scope = request.write_scope
    if ("Jira.Read" not in grants or scope.project_key not in _ids(auth.source_scopes.jira_project_keys, True)
            or any(key.rsplit("-", 1)[0] != scope.project_key for key in scope.targets)
            or (request.previous is not None and not scope.permits(request.previous))):
        raise HTTPException(403, "Jira proposal is outside the current scope")
    if not request.instruction.strip():
        raise HTTPException(422, "A Jira instruction is required")
    deadline = cancel.start(uuid.uuid4().hex, ASK_DEADLINE)
    try:
        with lifecycle.operation(request.company_id):
            result = jira_preview.preview(request.instruction, scope, request.previous)
            cancel.check()
            return result
    except (PermissionError, lifecycle.Inactive):
        raise HTTPException(403, "Jira proposal is outside the current scope") from None
    except (RuntimeError, cancel.TimeUp):
        raise HTTPException(503, "Jira preview unavailable") from None
    finally:
        cancel.finish(deadline)


@app.post("/internal/graph/read")
def read_graph(request: read_api.GraphRequest, x_internal_api_key: Optional[str] = Header(default=None)):
    _authorize(x_internal_api_key)
    try:
        with lifecycle.operation(request.scope.companyId):
            return read_api.read(request)
    except lifecycle.Inactive:
        raise HTTPException(403, "organization is unavailable") from None
    except Exception as exc:
        log.warning("graph read failed: %s", type(exc).__name__)
        raise HTTPException(503, "graph unavailable") from None


def _answer(request, correlation, deadline=None, background=False):
    """One question, start to end. In the background it has its own longer deadline and no chat scope:
    "latest message wins" would stop it the moment the user asks something else, which is the point."""
    question = request.question.strip()
    if not question:
        raise HTTPException(400, "question is empty")
    ctx = _ask_context(request)
    question, replied = _reply_block(question)
    if not question:
        raise HTTPException(400, "question is empty")
    quoted_excerpts = (list(request.quoted_excerpts) + replied)[-5:]
    question = _typed_keys(question, ctx.allowed_projects)
    history_sent = "history" in request.model_fields_set
    from syntrace_ai.assistant import timing
    timer = timing.begin()
    scope = (request.company_id, request.employee_id, request.conversation_id) if request.conversation_id else None
    from syntrace_ai.assistant.streaming import sink
    started = cancel.start(correlation, deadline or ASK_DEADLINE, scope=None if background else scope, register=sink.get() is None)
    def local_reply(text, source):
        cancel.check()
        if not history_sent:
            cancel.commit_if_current(lambda: conversation.remember(
                request.company_id, request.employee_id, request.conversation_id,
                question, text, []))
        timing.end(timer)
        return AskResponse(status="ok", answer=text, links=[], correlation_id=correlation, source=source)

    try:
        cancel.check()   # cancelled before it started
        if traceability_chat.matches(request):
            reply = traceability_chat.answer(request)
            cancel.check()
            timing.end(timer)
            return AskResponse(**reply, correlation_id=correlation)
        requirement_id = traceability_client.approval_id(request)
        if requirement_id is not None:
            confirmed = traceability_client.approved(request, requirement_id)
            cancel.check()
            if request.question.strip().startswith("هل"):
                text = "أيوه، المتطلب معتمد." if confirmed else "مقدرتش أتأكد من اعتماد المتطلب في نطاق صلاحياتك."
            else:
                text = "Yes, the requirement is approved." if confirmed else "I couldn't verify approval within your access scope."
            timing.end(timer)
            return AskResponse(status="ok" if confirmed else "no_results", answer=text,
                               links=[], correlation_id=correlation, source="traceability")
        if history_sent:
            turns = conversation.from_history([(t.question, t.answer) for t in request.history])
        else:
            cancel.commit_if_current(lambda: conversation.drop_last(
                request.company_id, request.employee_id, request.conversation_id, request.edited_turns))
            turns = conversation.recent(request.company_id, request.employee_id, request.conversation_id)
        turns = conversation.authorized_references(turns, ctx)
        from syntrace_ai.assistant import general
        if not (quoted_excerpts or request.added_to):
            # A "no" to the assistant's own last question is answered here; a "yes" or "تمام" to it is a
            # reply, not small talk, so it goes on to be read with that question.
            if not turns and not request.transcript:
                clarification = general.meeting_project_clarification(question, ctx)
                if clarification:
                    return local_reply(clarification, "clarification")
            no_thanks = conversation.declined(question, turns)
            if no_thanks:
                return local_reply(no_thanks, "chat")
            replying = conversation.answers_last(question, turns)
            if not request.transcript and not replying:
                social = general.social_reply(question, turns[-1][2] if turns else "")
                if social:
                    return local_reply(social, "chat")
                if general.asks_about_assistant(question):
                    reply = general.chat_result(question, _is_arabic(question))
                    cancel.check()
                    return local_reply(reply["answer"], "chat")
                if general.supplied_writing_request(question):
                    draft = general.write_from_message(question)
                    cancel.check()
                    if draft:
                        return local_reply(draft, "general")
                    raise HTTPException(503, "Draft generation is unavailable; please retry.")
                workspace_info = general.workspace_question(question, ctx)
                if workspace_info:
                    return local_reply(workspace_info, "general")
                definition = general.concept_definition(question)
                if definition:
                    return local_reply(definition, "general")
                clarification = general.personal_ticket_scope(question, ctx)
                if (not ctx.allowed_projects and not ctx.syntrace_projects and
                        general.KEY_RE.search(question.upper()) and
                        re.search(r"\b(?:status|assigned|commit)\b|حالتها|المسؤول", question, re.I)):
                    clarification = ("مفيش مشروع متاح لحسابك أقدر أراجع فيه التذكرة دي."
                                     if _is_arabic(question) else
                                     "I don’t have a project in scope where I can check that ticket.")
                if clarification:
                    return local_reply(clarification, "clarification")
            identity = general.profile_answer(question, request.employee_display_name)
            if identity:
                cancel.check()
                timing.end(timer)
                return AskResponse(status="ok", answer=identity, links=[], correlation_id=correlation,
                                   source="identity")
            overview = general.product_overview(question)
            if overview:
                cancel.check()
                timing.end(timer)
                return AskResponse(status="ok", answer=overview, links=[], correlation_id=correlation,
                                   source="general")
        if quoted_excerpts:
            turns = turns + conversation.authorized_references(
                conversation.quoted(quoted_excerpts), ctx
            )
        asked = conversation.merge([m[:2000] for m in request.added_to] + [question], turns) if request.added_to else question
        cancel.check()
        from syntrace_ai.assistant import meeting_only
        restricted = meeting_only.sources(asked)
        meeting = None if restricted else _chat_meeting(request, ctx, asked)
        if meeting is not None:
            log.info("ask correlation=%s meeting", correlation)
            timing.end(timer)
            cancel.check()
            info = meeting.get("meeting") or {}
            return AskMeetingResponse(status=meeting["status"], answer=meeting["answer"], links=[],
                                      correlation_id=correlation, source="meeting", meeting=info,
                                      choices=[str(c.get("name") if isinstance(c, dict) else c)
                                               for c in info.get("choices") or []][:4]
                                      if info.get("needsProject") else [])
        commit_keys = conversation.commit_followup_keys(question, turns) if not (restricted or request.added_to) else []
        if len(commit_keys) > 1:   # "commits?" after several tickets: ask which one first
            cancel.check()
            timing.end(timer)
            return AskResponse(status="ok",
                               answer=("تقصد كوميتات أنهي تذكرة؟" if _is_arabic(question)
                                       else "Which ticket's commits do you want?"),
                               links=[], correlation_id=correlation, source="clarification",
                               choices=[f"Commits for {key}" for key in commit_keys[:4]])
        if not request.added_to:
            asked = conversation.standalone(question, turns)
            if asked.strip() == question.strip() and conversation.answers_last(question, turns):
                # A "yes" the rewrite could not tie to what was offered: ask, rather than small talk.
                return local_reply("مش متأكد تقصد أعمل إيه بالظبط، ممكن تكتب طلبك كامل؟" if _is_arabic(question)
                                   or _is_arabic(turns[-1][2]) else
                                   "I'm not sure what you'd like me to do. Could you write the full request?",
                                   "clarification")
        result = generate_answer_result(asked, ctx) if sink.get() else _cached_answer(asked, ctx)
        cancel.check()   # cancelled while answering: this answer must not be returned or remembered
        try:
            if not sink.get() and names.has_arabic(result["answer"]):
                result["answer"] = names.latinize(result["answer"], names.people(ctx))
        except Exception as exc:
            log.warning("name check failed: %s", type(exc).__name__)
        cancel.check()
        if result["status"] == "ok" and result.get("source") != "partial" and not history_sent:
            cancel.commit_if_current(lambda: conversation.remember(
                request.company_id, request.employee_id, request.conversation_id,
                question, result["answer"], result["links"]))
    except cancel.TimeUp as exc:
        exhausted = isinstance(exc, cancel.BudgetExhausted)
        if exhausted:
            log.warning("ask budget exhausted correlation=%s reason=%s", correlation, exc)
        result = (None if exhausted else cancel.partial()) or {"status": "no_results", "links": [], "source": "timeout",
                                      "answer": TIME_UP_AR if _is_arabic(question) else TIME_UP_EN}
    except cancel.Cancelled:
        log.info("cancelled correlation=%s %s", correlation, timing.summary())
        timing.end(timer)
        raise HTTPException(409, "cancelled") from None
    except Exception as exc:
        log.error("ask failed correlation=%s error=%s %s", correlation, timing.error_label(exc), timing.summary())
        timing.end(timer)
        raise HTTPException(503, "assistant is unavailable") from None
    finally:
        cancel.finish(started)
    log.info("ask correlation=%s status=%s source=%s %s", correlation, result["status"], result.get("source"),
             timing.summary())
    timing.end(timer)
    _record_unanswered(question, request.company_id, result["status"], correlation)
    if result["status"] == "search_unavailable":
        log.error("search unavailable correlation=%s", correlation)
        raise HTTPException(503, "assistant is unavailable")
    return AskResponse(status=result["status"], answer=result["answer"], links=result["links"],
                       correlation_id=correlation,
                       source=result.get("source") or ("ticket" if result["status"] == "ok" else None),
                       choices=result.get("choices") or [])


def _chat_meeting(request, ctx, question):
    """Live meeting help when the chat is about a meeting going on, else None (the usual answer)."""
    if not request.conversation_id:
        return None
    auth = request.feature_authorization
    if not (request.permissions.can_use_meeting_agent and auth and "Meetings.UseAgent" in auth.effective_permissions):
        if request.transcript:   # a pasted meeting the user may not use: say so instead of answering on it
            return {"status": "ok", "meeting": None,
                    "answer": "مساعدة الـ meetings مش متاحة لحسابك. اسأل الأدمن في شركتك." if _is_arabic(question)
                    else "Meeting help is not available to your account. Ask your company's admin."}
        return None
    from syntrace_ai.meetings import meeting_notes
    try:
        return meeting_notes.chat_meetings().handle(meeting_notes.meeting_ctx(ctx), request.employee_id,
                                                    request.conversation_id, question, request.transcript,
                                                    request.meeting_date)
    except meeting_notes.MeetingError as exc:
        log.warning("chat meeting failed: %s", exc)
        return {"status": "ok", "answer": "مش قادر أساعد في الـ meeting دلوقتي، جرّب تاني." if _is_arabic(question)
                else "I can't help with the meeting right now; try again.", "meeting": None}
    except Exception as exc:   # the meeting store is down: the chat still answers the question
        log.warning("chat meeting unavailable: %s", type(exc).__name__)
        if request.transcript:
            return {"status": "ok", "answer": "مش قادر أقرا الـ meeting دلوقتي، ابعته تاني بعد شوية." if _is_arabic(question)
                    else "I can't read the meeting right now; send it again in a moment.", "meeting": None}
        return None


# ---------- Meeting notes ----------
# The backend decides who may submit and review, by each company's policy, and sends the company and projects from
# the JWT. This service checks that the source's project is one of them.

class MeetingRequest(CamelModel):
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    source_id: str = Field(min_length=1, max_length=200, pattern=r"^[A-Za-z0-9_.:-]+$")
    project_key: str = Field(min_length=1, max_length=100)
    source_type: Literal["online", "offline", "note", "pdf"]
    title: Optional[str] = Field(default=None, max_length=300)
    meeting_date: Optional[str] = Field(default=None, max_length=40)
    text: Optional[str] = Field(default=None, max_length=400_000)
    pdf_base64: Optional[str] = Field(default=None, max_length=13_981_016)
    pdf_kind: Optional[Literal["transcript", "client_document"]] = None
    created_by: Optional[str] = Field(default=None, max_length=200)
    linked_source_id: Optional[str] = Field(default=None, max_length=200)
    glossary: List[str] = Field(default_factory=list, max_length=200)   # words the team adds


class ReviewRequest(CamelModel):
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    reviewer_id: str = Field(min_length=1, max_length=200)
    approve: List[str] = Field(default_factory=list, max_length=500)
    delete: List[str] = Field(default_factory=list, max_length=500)
    links: Dict[str, List[str]] = Field(default_factory=dict, max_length=500)   # item id -> confirmed suggested keys


class DraftSubtask(jira_preview.Model):
    title: jira_preview.Short
    tag: jira_preview.Short | None = None
    assignee: jira_preview.Short | None = None


class DraftReviewRequest(CamelModel):
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(max_length=5000)
    reviewer_id: str = Field(min_length=1, max_length=200)
    expected_revision: int = Field(ge=0)
    action: Literal["save", "approve"]
    title: jira_preview.Short | None = None
    description: str | None = Field(default=None, max_length=4000)
    acceptance: list[jira_preview.Short] | None = Field(default=None, max_length=50)
    subtasks: list[DraftSubtask] | None = Field(default=None, max_length=50)

    model_config = ConfigDict(extra="forbid")


class ScopeRequest(CamelModel):
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)


def _meeting_ctx(company_id, projects):
    return AccessContext(company_id, tuple(p.strip().upper() for p in projects if p.strip()))


def _meeting_call(company, work, correlation):
    from syntrace_ai.meetings import meeting_notes
    try:
        with lifecycle.operation(company):
            return work(meeting_notes)
    except lifecycle.Inactive:
        raise HTTPException(403, "organization unavailable") from None
    except meeting_notes.MeetingError as exc:
        if exc.status >= 500:
            log.error("meeting call failed correlation=%s error=%s", correlation, type(exc).__name__)
        raise HTTPException(exc.status, str(exc)) from None
    except HTTPException:
        raise
    except Exception as exc:
        log.error("meeting call failed correlation=%s error=%s", correlation, type(exc).__name__)
        raise HTTPException(503, "meeting notes are unavailable") from None


def _reserve_publication(source, draft, request):
    from syntrace_ai.meetings import publication

    identity = request.model_dump(by_alias=True, exclude={"allowed_projects", "expected_draft"})
    expected = request.expected_draft.model_dump(by_alias=True)
    return _meeting_call(request.company_id, lambda _: publication.reserve(
        source, draft, identity, expected), request.publication_id)


def _complete_publication(source, draft, request):
    from syntrace_ai.meetings import publication

    identity = request.model_dump(by_alias=True, exclude={"allowed_projects", "issues"})
    issues = [issue.model_dump(by_alias=True) for issue in request.issues]
    return _meeting_call(request.company_id, lambda _: publication.complete(
        source, draft, identity, issues), request.publication_id)


app.include_router(publication_router(_authorize, _reserve_publication, _complete_publication))


def _stated_criteria(entries):
    """The backend and Flutter require strings. Keep structured evidence in the graph."""
    output = []
    for entry in entries or ():
        if isinstance(entry, str):
            output.append(entry)
            continue
        if not isinstance(entry, dict):
            raise ValueError("Invalid meeting criterion")
        criterion, quote = entry.get("criterion"), entry.get("quote")
        if not all(isinstance(v, str) and v.strip() for v in (criterion, quote)):
            raise ValueError("Missing criterion or evidence")
        output.append(criterion if criterion == quote else f"{criterion} — “{quote}”")
    return output


def _meeting_response(result, correlation):
    """camelCase for the backend."""
    source, items = result["source"], result["items"]
    body = {
        "sourceId": source["source_id"], "sourceType": source["source_type"], "title": source["title"],
        "meetingDate": source["meeting_date"], "projectKey": source["project_key"], "status": source["status"],
        "linkedSourceId": source.get("linked_source_id"), "error": source.get("error"),
        "unresolvedReferences": source.get("unresolved_keys") or [],
        "rejectedItems": source.get("rejected_items") or 0,
        "summary": source.get("summary"), "notes": source.get("notes"),
        "analysisError": source.get("analysis_error"), "runInfo": source.get("run_info") or {},
        "scope": {"agreed": (source.get("scope") or {}).get("agreed") or [],
                  "outOfScope": (source.get("scope") or {}).get("out_of_scope") or [],
                  "open": (source.get("scope") or {}).get("open") or []},
        "items": [{"id": i["uid"], "type": i["type"], "text": i["text"], "evidence": i["evidence"],
                   "evidenceLines": i.get("lines") or [],
                   **({"evidencePages": i["pages"]} if i.get("pages") else {}),
                   **({"evidenceSegments": [{"segmentId": segment, "sequenceNumber": number}
                                            for segment, number in zip(i["segment_ids"], i["lines"], strict=True)]}
                      if i.get("segment_ids") else {}),
                   "owner": i["owner"], "due": i["due"], "needsReview": i["needs_review"], "status": i["status"],
                   "jiraLinks": i["links"], "suggestedLinks": i.get("suggested") or [],
                   "speaker": i.get("speaker"), "relation": i.get("relation"),
                   "relatedKeys": i.get("related_keys") or [], "relationNote": i.get("relation_note"),
                   "userStory": i.get("user_story"), "category": i.get("category"), "clarity": i.get("clarity"),
                   "clarifyingQuestion": i.get("clarify_question"), "priority": i.get("priority"),
                   "priorityQuote": i.get("priority_quote"), "acceptanceSaid": _stated_criteria(i.get("acceptance_said")),
                   "acceptanceSuggested": i.get("acceptance_suggested") or [],
                   "answeredBy": [{"id": a["uid"], "text": a["text"], "meetingDate": a["date"], "title": a["title"]}
                                  for a in i.get("answered_by") or []],
                   "relatedEarlier": [{"id": e["uid"], "type": e["type"], "text": e["text"], "meetingDate": e["date"],
                                       "title": e["title"]} for e in i.get("earlier") or []],
                   "drafts": [{"id": d["uid"], "title": d["title"], "description": d.get("description"),
                               "acceptance": d.get("acceptance") or [], "subtasks": d.get("subtasks") or [],
                               "storyPoints": d.get("story_points"), "estimateHours": d.get("estimate_hours"),
                               "estimateBasedOn": d.get("estimate_based_on") or [], "status": d.get("status"),
                               "revision": d.get("revision") or 0, "stale": bool(d.get("stale")),
                               # SYNT-920: the label to put on the Jira ticket made from this draft; the ticket
                               # comes back through the webhook linked to it (status "published", jiraKey)
                               "jiraLabel": d.get("jira_label"), "jiraKey": d.get("jira_key")}
                              for d in i.get("drafts") or []]} for i in items],
        "correlationId": correlation,
    }
    if source.get("pdf_kind"):
        body.update(pdfKind=source["pdf_kind"], pageCount=source.get("page_count"),
                    ocrPages=source.get("ocr_pages") or [], unreadablePages=source.get("unreadable_pages") or [])
    if source.get("capture_incomplete") is not None:
        body["captureIncomplete"] = source["capture_incomplete"]
    if "indexed" in result:
        body["indexed"] = result["indexed"]
    return body


@app.get("/internal/meeting-pdf/{source_id}/presence")
def original_presence(source_id: str, company_id: str = Query(alias="companyId", min_length=1),
                      project: str = Query(alias="projectKey", min_length=1),
                      x_internal_api_key: Optional[str] = Header(default=None)):
    """A failed read or a mismatched scope must never authorize PDF cleanup."""
    _authorize(x_internal_api_key)
    try:
        canonical = str(uuid.UUID(source_id))
    except ValueError:
        raise HTTPException(400, "Invalid source ID") from None
    if canonical != source_id:
        raise HTTPException(400, "Invalid source ID")

    def check(mn):
        uid = mn.source_uid(company_id, source_id)
        rows = mn.run_query("MATCH (s:Source {uid:$uid}) RETURN s.tenant_id AS tenant, "
                            "s.project_key AS project, s.source_type AS kind LIMIT 2", uid=uid)
        if not isinstance(rows, list):
            raise HTTPException(503, "Source status unavailable")
        if rows and (len(rows) != 1 or rows[0]["tenant"] != company_id or
                     rows[0]["project"] != project.strip().upper() or rows[0]["kind"] != "pdf"):
            raise HTTPException(409, "Source scope mismatch")
        return {"sourceId": source_id, "companyId": company_id, "projectKey": project,
                "present": bool(rows)}

    return _meeting_call(company_id, check, uuid.uuid4().hex)


@app.post("/internal/meeting-pdf/pages/{number}")
async def meeting_pdf_page(number: int, request: Request, x_internal_api_key: Optional[str] = Header(default=None)):
    from starlette.concurrency import run_in_threadpool
    from syntrace_ai.meetings.pdf_input import MAX_PDF_BYTES, render_page
    from syntrace_ai.meetings.errors import MeetingError

    _authorize(x_internal_api_key)
    if request.headers.get("content-type") != "application/pdf":
        raise HTTPException(415, "Expected application/pdf")
    data = bytearray()
    async for chunk in request.stream():
        if len(data) + len(chunk) > MAX_PDF_BYTES:
            raise HTTPException(413, "PDF too large")
        data.extend(chunk)
    try:
        png = await run_in_threadpool(render_page, bytes(data), number)
    except MeetingError as exc:
        raise HTTPException(exc.status, str(exc)) from None
    return Response(png, media_type="image/png", headers={"Cache-Control": "no-store"})


@app.post("/meetings", status_code=202)
def create_meeting(request: MeetingRequest, x_internal_api_key: Optional[str] = Header(default=None),
                   x_correlation_id: Optional[str] = Header(default=None)):
    """Accept a transcript, notes or PDF and extract its items in the background. The reply comes at once
    with status `processing`; GET /meetings/{id} shows `pending_review` (or `failed` with an error) when
    it is done. Sending the same sourceId again restarts it, until it is approved."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    result = _meeting_call(ctx.tenant_id, lambda m: m.submit_source(
        ctx, request.source_id, request.project_key, request.source_type, request.title, request.meeting_date,
        request.text, request.pdf_base64, request.created_by, request.linked_source_id,
        glossary=request.glossary, pdf_kind=request.pdf_kind), correlation)
    return _meeting_response(result, correlation)


@app.get("/meetings/{source_id}")
def get_meeting(source_id: str, company_id: str = Query(alias="companyId", min_length=1),
                allowed_projects: str = Query(alias="allowedProjects", default=""),
                x_internal_api_key: Optional[str] = Header(default=None),
                x_correlation_id: Optional[str] = Header(default=None)):
    """allowedProjects is a comma-separated list."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    return _meeting_response(_meeting_call(ctx.tenant_id, lambda m: m.get_source(ctx, source_id), correlation), correlation)


@app.post("/meetings/{source_id}/review")
def review_meeting(source_id: str, request: ReviewRequest, x_internal_api_key: Optional[str] = Header(default=None),
                   x_correlation_id: Optional[str] = Header(default=None)):
    """Approve or delete items, and confirm suggested tickets with `links`. When no item is left pending,
    the source is approved and searchable, without the text of the deleted items."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    result = _meeting_call(ctx.tenant_id, lambda m: m.review_source(ctx, source_id, request.approve, request.delete,
                                                     request.reviewer_id, request.links), correlation)
    _answers.clear()   # cached answers must not hide newly approved meetings
    return _meeting_response(result, correlation)


@app.post("/meetings/{source_id}/drafts/{draft_id}/review")
def review_meeting_draft(source_id: str, draft_id: str, request: DraftReviewRequest,
                         x_internal_api_key: Optional[str] = Header(default=None),
                         x_correlation_id: Optional[str] = Header(default=None)):
    _authorize(x_internal_api_key)
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    correlation = x_correlation_id or uuid.uuid4().hex
    fields = request.model_dump(include={"title", "description", "acceptance", "subtasks"}, exclude_none=True)
    if request.action == "save" and not fields:
        raise HTTPException(422, "No draft changes supplied")
    result = _meeting_call(ctx.tenant_id, lambda m: m.review_draft(
        ctx, source_id, draft_id, request.expected_revision, fields, request.action == "approve",
        request.reviewer_id), correlation)
    return _meeting_response(result, correlation)


@app.post("/meetings/{source_id}/retry", status_code=202)
def retry_meeting(source_id: str, request: ScopeRequest, x_internal_api_key: Optional[str] = Header(default=None),
                  x_correlation_id: Optional[str] = Header(default=None)):
    """Read a failed meeting again from the text it was sent with (409 when it did not fail)."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    return _meeting_response(_meeting_call(ctx.tenant_id, lambda m: m.retry_source(ctx, source_id), correlation), correlation)


@app.get("/projects/{project_key}/meetings")
def list_meetings(project_key: str, company_id: str = Query(alias="companyId", min_length=1),
                  allowed_projects: str = Query(alias="allowedProjects", default=""),
                  status: Optional[str] = Query(default=None, max_length=20),
                  x_internal_api_key: Optional[str] = Header(default=None),
                  x_correlation_id: Optional[str] = Header(default=None)):
    """The project's meetings, newest first, without their text or items (`status` narrows the list)."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    found = _meeting_call(ctx.tenant_id, lambda m: m.list_sources(ctx, project_key, status or None), correlation)
    return {"meetings": [{"sourceId": s["source_id"], "sourceType": s["source_type"], "title": s.get("title"),
                          **({"pdfKind": s["pdf_kind"]} if s.get("pdf_kind") else {}),
                          "meetingDate": s.get("meeting_date"), "status": s["status"], "projectKey": s["project_key"],
                          "error": s.get("error"), "linkedSourceId": s.get("linked_source_id"),
                          "createdAt": s.get("created_at"), "createdBy": s.get("created_by"),
                          "items": s["items"], "toReview": s["to_review"]} for s in found],
            "correlationId": correlation}


@app.delete("/meetings/{source_id}", status_code=204)
def delete_meeting(source_id: str, company_id: str = Query(alias="companyId", min_length=1),
                   allowed_projects: str = Query(alias="allowedProjects", default=""),
                   x_internal_api_key: Optional[str] = Header(default=None),
                   x_correlation_id: Optional[str] = Header(default=None)):
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    _meeting_call(ctx.tenant_id, lambda m: m.delete_source(ctx, source_id), correlation)
    _answers.clear()
    return Response(status_code=204)


# ---------- The notes as a text the user edits, and the requirements PDF ----------

class DocumentRequest(CamelModel):
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    text: str = Field(min_length=1, max_length=40_000)
    edited_by: Optional[str] = Field(default=None, max_length=200)


class RewriteRequest(CamelModel):
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    instruction: str = Field(min_length=1, max_length=500)
    part: Optional[str] = Field(default=None, max_length=8000)   # the selected lines; empty: all the notes


@app.get("/meetings/{source_id}/document")
def get_meeting_document(source_id: str, company_id: str = Query(alias="companyId", min_length=1),
                         allowed_projects: str = Query(alias="allowedProjects", default=""),
                         x_internal_api_key: Optional[str] = Header(default=None),
                         x_correlation_id: Optional[str] = Header(default=None)):
    """The meeting notes as the text the user reads, edits and copies."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    return dict(_meeting_call(ctx.tenant_id, lambda m: m.document(ctx, source_id), correlation), correlationId=correlation)


@app.put("/meetings/{source_id}/document")
def save_meeting_document(source_id: str, request: DocumentRequest, x_internal_api_key: Optional[str] = Header(default=None),
                          x_correlation_id: Optional[str] = Header(default=None)):
    """Save the edited notes: the edits go back to the items (changed, added by the user, removed)."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    result = _meeting_call(ctx.tenant_id, lambda m: m.edit_document(ctx, source_id, request.text, request.edited_by), correlation)
    response = _meeting_response(result, correlation)
    response["changes"] = result.get("changes")
    return response


@app.post("/meetings/{source_id}/document/rewrite")
def rewrite_meeting_document(source_id: str, request: RewriteRequest,
                             x_internal_api_key: Optional[str] = Header(default=None),
                             x_correlation_id: Optional[str] = Header(default=None)):
    """The agent's proposal for an edit the user asked for; nothing is saved until the user saves it."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    result = _meeting_call(ctx.tenant_id, lambda m: m.rewrite_document(ctx, source_id, request.instruction, request.part), correlation)
    return dict(result, correlationId=correlation)


@app.get("/meetings/{source_id}/requirements.pdf")
def meeting_requirements_pdf(source_id: str, company_id: str = Query(alias="companyId", min_length=1),
                             allowed_projects: str = Query(alias="allowedProjects", default=""),
                             x_internal_api_key: Optional[str] = Header(default=None),
                             x_correlation_id: Optional[str] = Header(default=None)):
    """The approved meeting's requirements as a PDF."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    data = _meeting_call(ctx.tenant_id, lambda m: m.requirements_pdf(ctx, source_id), correlation)
    safe = re.sub(r"[^A-Za-z0-9_.-]", "_", source_id)[:80] or "meeting"
    return Response(content=data, media_type="application/pdf",
                    headers={"Content-Disposition": f'attachment; filename="{safe}-requirements.pdf"'})


# ---------- Requirement memory and open questions ----------

class EditRequirementRequest(CamelModel):
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    text: str = Field(min_length=1, max_length=400)
    edited_by: str = Field(min_length=1, max_length=200)


def _requirement_json(r):
    return {"id": r["uid"], "text": r["text"], "status": r["status"], "projectKey": r["project_key"],
            "updatedAt": r.get("updated_at"),
            "changes": [{"type": c["type"], "before": c.get("before"), "after": c.get("after"), "note": c.get("note"),
                         "quote": c.get("quote"), "lines": c.get("lines") or [], "at": c.get("at"), "by": c.get("by"),
                         "meeting": c.get("meeting"), "meetingDate": c.get("meeting_date")}
                        for c in r.get("changes") or []]}


@app.get("/projects/{project_key}/requirements")
def list_requirements(project_key: str, company_id: str = Query(alias="companyId", min_length=1),
                      allowed_projects: str = Query(alias="allowedProjects", default=""),
                      q: Optional[str] = Query(default=None, max_length=300),
                      x_internal_api_key: Optional[str] = Header(default=None),
                      x_correlation_id: Optional[str] = Header(default=None)):
    """The project's requirements with their story across meetings (`q` narrows to what it is about)."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    project = project_key.strip().upper()

    def work(m):
        m._check_scope(ctx, project)
        return m.requirement_history(ctx, question=q, project=project)
    return {"requirements": [_requirement_json(r) for r in _meeting_call(ctx.tenant_id, work, correlation)],
            "correlationId": correlation}


@app.patch("/requirements/{requirement_id}")
def edit_requirement(requirement_id: str, request: EditRequirementRequest,
                     x_internal_api_key: Optional[str] = Header(default=None),
                     x_correlation_id: Optional[str] = Header(default=None)):
    """A team member rewords a requirement; its history keeps an "edited" change with who did it."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    found = _meeting_call(ctx.tenant_id, lambda m: m.edit_requirement(ctx, requirement_id, request.text, request.edited_by),
                          correlation)
    _answers.clear()
    return {"requirements": [_requirement_json(r) for r in found], "correlationId": correlation}


@app.get("/projects/{project_key}/open-questions")
def list_open_questions(project_key: str, company_id: str = Query(alias="companyId", min_length=1),
                        allowed_projects: str = Query(alias="allowedProjects", default=""),
                        x_internal_api_key: Optional[str] = Header(default=None),
                        x_correlation_id: Optional[str] = Header(default=None)):
    """Questions asked in approved meetings that no later meeting answered: the list for the next meeting."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    found = _meeting_call(ctx.tenant_id, lambda m: m.open_questions(ctx, project_key.strip().upper()), correlation)
    return {"openQuestions": [{"id": q["uid"], "text": q["text"], "quote": q.get("quote"), "meeting": q.get("meeting"),
                               "meetingDate": q.get("date")} for q in found], "correlationId": correlation}


# ---------- Live meeting session ----------
# Read-only help during a meeting: nothing reaches Jira or the project's memory before review and approval.

class LiveStartRequest(CamelModel):
    transcript_mode: Optional[Literal["paged-v1"]] = None
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    project_key: str = Field(min_length=1, max_length=100)
    title: Optional[str] = Field(default=None, max_length=300)
    started_by: Optional[str] = Field(default=None, max_length=200)


class LiveAssistRequest(CamelModel):
    evidence_scope: Optional[LiveEvidenceScope] = None
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    transcript_ref: Optional[TranscriptRef] = None
    transcript: Optional[str] = Field(default=None, max_length=400_000)
    question: Optional[str] = Field(default=None, max_length=400)
    dismiss: List[str] = Field(default_factory=list, max_length=100)   # suggestion ids asked or not needed


class LiveEndRequest(CamelModel):
    capture_incomplete: bool = False
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    transcript_ref: Optional[TranscriptRef] = None
    transcript: Optional[str] = Field(default=None, max_length=400_000)
    meeting_date: Optional[str] = Field(default=None, max_length=40)
    created_by: Optional[str] = Field(default=None, max_length=200)


def _suggestion_json(g):
    ref = g.get("ref")
    return {"id": g["id"], "kind": g["kind"], "text": g["text"], "quote": g.get("quote"), "lines": g.get("lines") or [],
            "done": g.get("done", False),
            "ref": {"type": ref["type"], "id": ref["uid"], "text": ref["text"], "where": ref.get("where")} if ref else None}


def _live_view(v, correlation):
    extra = {}
    if v.get("evidence_scope_id"):
        extra["evidenceScopeId"] = v["evidence_scope_id"]
    if v.get("mode"):
        extra.update(transcriptMode=v["mode"], processedThroughSequence=v["processed"])
        if v.get("through") is not None:
            extra["transcriptThroughSequence"] = v["through"]
    return {**extra, "sessionId": v["session_id"], "projectKey": v.get("wire_project") or v["project"], "title": v.get("title"), "status": v["status"],
            "linesSeen": v["lines_seen"], "startedAt": v.get("started_at"), "sourceId": v.get("source_id"),
            "suggestions": [_suggestion_json(g) for g in v["suggestions"]], "correlationId": correlation}


def _live_write(ctx, sid, action, request, key, correlation, *, requested_id=None):
    def render(live, result):
        if action == "start":
            view = result or live.start(ctx, sid, request.project_key, request.title, request.started_by)
            return _live_view(view, correlation)
        if action == "delete":
            return live.delete(ctx, sid)
        if action == "end":
            result = result or live.end(ctx, sid, request.transcript, request.meeting_date, request.created_by)
            return _end_response(result, correlation)
        if action == "wrap-up":
            if result is None:
                result = live.wrap_up(ctx, sid, request.transcript)
        elif result is None:
            result = live.assist(ctx, sid, request.transcript or "", request.question, request.dismiss)
        body = {"suggestions": [_suggestion_json(g) for g in result["suggestions"]], "correlationId": correlation}
        if action == "assist":
            answer = result.get("answer")
            body.update(linesSeen=result["lines_seen"], answer={
                "text": answer["text"], "quote": answer.get("quote"), "lines": answer.get("lines") or []
            } if answer else None)
        if "processedThroughSequence" in result:
            body["processedThroughSequence"] = result["processedThroughSequence"]
        return body

    result = _meeting_call(ctx.tenant_id, lambda m: live_operations.execute(
        m, ctx, sid, action, request, key, render), correlation)
    # A replay reuses the business result, but the HTTP caller validates
    # its own correlation ID. Keep the original operation record immutable.
    if requested_id and isinstance(result, dict):
        return {**result, "correlationId": requested_id}
    return result


@app.get("/live-sessions/{session_id}/operations/{operation_id}")
def read_live_operation(session_id: str, operation_id: str, company_id: str = Query(alias="companyId", min_length=1),
                        allowed_projects: str = Query(alias="allowedProjects", default=""),
                        x_internal_api_key: Optional[str] = Header(default=None)):
    _authorize(x_internal_api_key)
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    return _meeting_call(company_id, lambda _: live_operations.read(ctx, session_id, operation_id), uuid.uuid4().hex)


@app.put("/live-sessions/{session_id}")
def start_live_session(session_id: str, request: LiveStartRequest, x_internal_api_key: Optional[str] = Header(default=None),
                       x_meeting_operation_id: Optional[str] = Header(default=None),
                       x_correlation_id: Optional[str] = Header(default=None)):
    """Start (or reopen) a live session for a meeting. The id is the backend's."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    if not re.fullmatch(r"[A-Za-z0-9_.:-]{1,200}", session_id):
        raise HTTPException(400, "bad session id")
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    return _live_write(ctx, session_id, "start", request, x_meeting_operation_id, correlation, requested_id=x_correlation_id)


@app.post("/live-sessions/{session_id}/assist")
def assist_live_session(session_id: str, request: LiveAssistRequest, x_internal_api_key: Optional[str] = Header(default=None),
                        x_meeting_operation_id: Optional[str] = Header(default=None),
                        x_correlation_id: Optional[str] = Header(default=None)):
    """Send the transcript so far (and a question, if any): only help not given before comes back."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    return _live_write(ctx, session_id, "assist", request, x_meeting_operation_id, correlation, requested_id=x_correlation_id)


@app.get("/live-sessions/{session_id}")
def get_live_session(session_id: str, company_id: str = Query(alias="companyId", min_length=1),
                     allowed_projects: str = Query(alias="allowedProjects", default=""),
                     x_internal_api_key: Optional[str] = Header(default=None),
                     x_correlation_id: Optional[str] = Header(default=None)):
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    return _live_view(_meeting_call(ctx.tenant_id, lambda m: m.live_sessions().view(ctx, session_id), correlation), correlation)


class LiveWrapUpRequest(CamelModel):
    evidence_scope: Optional[LiveEvidenceScope] = None
    company_id: str = Field(min_length=1, max_length=200)
    allowed_projects: List[str] = Field(default_factory=list, max_length=5000)
    transcript_ref: Optional[TranscriptRef] = None
    transcript: Optional[str] = Field(default=None, max_length=400_000)


@app.post("/live-sessions/{session_id}/wrap-up")
def wrap_up_live_session(session_id: str, request: LiveWrapUpRequest,
                         x_internal_api_key: Optional[str] = Header(default=None),
                         x_meeting_operation_id: Optional[str] = Header(default=None),
                         x_correlation_id: Optional[str] = Header(default=None)):
    """Before ending: everything the meeting has not covered yet (details never asked, unclear points,
    open questions from earlier meetings), so the team asks now instead of calling the client again."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    if not request.transcript_ref and not request.transcript:
        raise HTTPException(422, "transcript required")
    return _live_write(ctx, session_id, "wrap-up", request, x_meeting_operation_id, correlation, requested_id=x_correlation_id)


@app.post("/live-sessions/{session_id}/end")
def end_live_session(session_id: str, request: LiveEndRequest, x_internal_api_key: Optional[str] = Header(default=None),
                     x_meeting_operation_id: Optional[str] = Header(default=None),
                     x_correlation_id: Optional[str] = Header(default=None)):
    """End the session: questions for the next meeting, and the transcript (when sent) starts the usual
    after-meeting extraction as an online meeting source (`sourceId`)."""
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(request.company_id, request.allowed_projects)
    return _live_write(ctx, session_id, "end", request, x_meeting_operation_id, correlation, requested_id=x_correlation_id)


def _end_response(result, correlation):
    nxt = result["next_meeting"]
    extra = {k: result[k] for k in ("transcriptThroughSequence",) if k in result}
    if extra:
        extra["transcriptMode"] = "paged-v1"
    return {**extra,
            "sessionId": result["session_id"], "status": result["status"], "sourceId": result.get("source_id"),
            "nextMeeting": {"notAsked": nxt["not_asked"],
                            "openQuestions": [{"id": q["uid"], "text": q["text"], "meeting": q.get("meeting"),
                                               "meetingDate": q.get("date")} for q in nxt["open_questions"]]},
            "correlationId": correlation}


@app.delete("/live-sessions/{session_id}", status_code=204)
def delete_live_session(session_id: str, company_id: str = Query(alias="companyId", min_length=1),
                        allowed_projects: str = Query(alias="allowedProjects", default=""),
                        x_internal_api_key: Optional[str] = Header(default=None),
                        x_correlation_id: Optional[str] = Header(default=None)):
    _authorize(x_internal_api_key)
    correlation = x_correlation_id or uuid.uuid4().hex
    ctx = _meeting_ctx(company_id, allowed_projects.split(","))
    _live_write(ctx, session_id, "delete", None, None, correlation)
    return Response(status_code=204)


# ---------- Late answers (SYNT-1227) ----------
ASK_FOREGROUND_SECONDS = float(os.getenv("ASK_FOREGROUND_SECONDS", "20"))
ASK_BACKGROUND_SECONDS = float(os.getenv("ASK_BACKGROUND_SECONDS", "600"))
BACKGROUND_KEEP_SECONDS = float(os.getenv("ASK_BACKGROUND_KEEP_SECONDS", "1800"))   # a finished answer waits this long
BACKGROUND_PER_EMPLOYEE = int(os.getenv("ASK_BACKGROUND_PER_EMPLOYEE", "2"))
BACKGROUND_WORKERS = int(os.getenv("ASK_BACKGROUND_WORKERS", "8"))
_jobs = {}             # correlation -> Job
_jobs_lock = _stream_lock
_pool = None


class Job:
    def __init__(self, company_id, employee_id, future, revision=None, request_digest=None):
        self.request_digest = request_digest
        self.revision = revision
        self.company_id, self.employee_id, self.future = company_id, employee_id, future
        self.finished_at = None


def _executor():
    global _pool
    if _pool is None:
        from concurrent.futures import ThreadPoolExecutor
        _pool = ThreadPoolExecutor(BACKGROUND_WORKERS, thread_name_prefix="ask-background")
    return _pool


def _forget_old_jobs(now):
    for correlation, job in list(_jobs.items()):
        if job.future.done() and job.finished_at is None:
            job.finished_at = now
        if job.finished_at is not None and now - job.finished_at > BACKGROUND_KEEP_SECONDS:
            del _jobs[correlation]


def _working(correlation):
    from fastapi.responses import JSONResponse
    return JSONResponse(status_code=202, content={"status": "working", "correlationId": correlation})


def _job_result(job, correlation):
    """The finished question as /ask would have answered it, or 202 while it is still working."""
    if not job.future.done():
        return _working(correlation)
    _check_organization(job.company_id, job.revision)
    return job.future.result()   # an HTTPException (403, 409 cancelled, 503) is raised as /ask would


def _check_organization(company, expected=None):
    try:
        if expected is None:
            return lifecycle.revision(company)
        lifecycle.check(company, expected)
        return expected
    except lifecycle.Inactive:
        raise HTTPException(403, "organization unavailable") from None
    except lifecycle.Unavailable:
        raise HTTPException(503, "organization lifecycle unavailable") from None


def _ask_in_background(request, correlation, arrived=None):
    import contextvars
    from concurrent.futures import wait
    _ask_context(request)
    revision = _check_organization(request.company_id)
    # Omitted history and an explicit empty history have different semantics.
    body = json.dumps(request.model_dump(mode="json", exclude_unset=True), sort_keys=True, separators=(",", ":"))
    digest = hashlib.sha256(body.encode("utf-8")).digest()
    now = time.monotonic()
    with _jobs_lock:
        _forget_old_jobs(now)
        if correlation in _streams or correlation in _foreground:
            raise HTTPException(409, "correlation id in use")
        job = _jobs.get(correlation)
        if job is not None:   # the backend sent the same question again (a retry): the same job
            if ((job.company_id, job.employee_id) != (request.company_id, request.employee_id)
                    or job.revision != revision or job.request_digest != digest):
                raise HTTPException(409, "correlation id in use")
        else:
            running = sum(1 for j in _jobs.values() if not j.future.done()
                          and (j.company_id, j.employee_id) == (request.company_id, request.employee_id))
            if running >= BACKGROUND_PER_EMPLOYEE:
                # They share one model limit: more at once only makes every one of them slower.
                raise HTTPException(429, "too many questions in progress")
            future = _executor().submit(contextvars.copy_context().run, _guarded_answer, request, correlation,
                                        ASK_BACKGROUND_SECONDS, True, revision, arrived)
            job = _jobs[correlation] = Job(request.company_id, request.employee_id, future, revision, digest)
    wait([job.future], timeout=ASK_FOREGROUND_SECONDS)
    return _job_result(job, correlation)


@app.get("/ask/{correlation_id}", response_model=Union[AskMeetingResponse, AskResponse], response_model_by_alias=True)
def get_ask(correlation_id: str, company_id: str = Query(alias="companyId", min_length=1),
            employee_id: str = Query(alias="employeeId", min_length=1),
            x_internal_api_key: Optional[str] = Header(default=None)):
    """A background question: 202 while it works, then its answer (kept ASK_BACKGROUND_KEEP_SECONDS).
    404 when it is unknown: never asked, expired, asked by someone else, or lost in a restart."""
    _authorize(x_internal_api_key)
    with _jobs_lock:
        _forget_old_jobs(time.monotonic())
        job = _jobs.get(correlation_id)
    if job is None or (job.company_id, job.employee_id) != (company_id, employee_id):
        raise HTTPException(404, "unknown question")
    return _job_result(job, correlation_id)


@app.delete("/ask/{correlation_id}", status_code=204)
def cancel_ask(correlation_id: str, x_internal_api_key: Optional[str] = Header(default=None)):
    """The user added a message before this question's answer came back: stop working on it."""
    _authorize(x_internal_api_key)
    if not correlation_id or len(correlation_id) > 200:
        raise HTTPException(400, "bad correlation id")
    cancel.cancel(correlation_id)
    return Response(status_code=204)


@app.get("/health")
def health(response: Response):
    try:
        run_query("RETURN 1 AS ok")
        return {"status": "ok"}
    except Exception as exc:
        log.error("health check failed: %s", type(exc).__name__)
        response.status_code = 503
        return {"status": "unavailable"}
