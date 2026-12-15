"""One live mutation and its recovery result commit together in Neo4j."""
import hashlib
import json
import re
from copy import copy
from functools import partial

from syntrace_ai import lifecycle
from syntrace_ai.meetings import live_evidence
from syntrace_ai.meetings.errors import MeetingError
from syntrace_ai.meetings.session import session_uid
from syntrace_ai.meetings.paged_transcript import apply_pages


def _lock(tx, ctx, sid):
    # Serialize all writers, including legacy callers, before reading the cursor.
    row = tx.run("""
        MATCH (s:LiveSession {uid:$uid,tenant_id:$company,session_id:$sid})
        WHERE s.project_key IN $allowed
        SET s._op_lock=true REMOVE s._op_lock
        RETURN properties(s) AS state
        """, uid=session_uid(ctx.tenant_id, sid), company=ctx.tenant_id, sid=sid,
        allowed=list(ctx.allowed_projects)).single(strict=False)
    if not row:
        raise MeetingError("live session not found", 404)
    return row["state"]


def _find(tx, state, key):
    return tx.run("""
        MATCH (s:LiveSession {uid:$uid,tenant_id:$tenant})-[:HAS_OPERATION]->
              (o:LiveOperation {operation_id:$key,tenant_id:$tenant,project_key:$project})
        RETURN properties(o) AS op
        """, uid=state["uid"], tenant=state["tenant_id"], project=state["project_key"], key=key).single()


def _save(tx, state, key, action, digest, result):
    tx.run("""
        MATCH (s:LiveSession {uid:$uid,tenant_id:$tenant})
        CREATE (s)-[:HAS_OPERATION]->(:LiveOperation {operation_id:$key,tenant_id:$tenant,
            project_key:$project,action:$action,digest:$digest,result:$result,revision:$revision,
            status:$status,safe_to_retry:$safe})
        """, uid=state["uid"], tenant=state["tenant_id"], project=state["project_key"],
        key=key, action=action, digest=digest, revision=lifecycle.current_revision(),
        status="failed" if result is None else "completed", safe=result is None,
        result=json.dumps(result, ensure_ascii=False, allow_nan=False) if result is not None else None).consume()


def read(ctx, sid, key):
    from syntrace_ai.graph.query_engine import get_driver
    with get_driver().session() as db:
        row = db.run("""
            MATCH (s:LiveSession {uid:$uid,tenant_id:$tenant,session_id:$sid})-[:HAS_OPERATION]->
                  (o:LiveOperation {tenant_id:$tenant,operation_id:$key,revision:$revision})
            WHERE s.project_key IN $allowed AND o.project_key=s.project_key
            RETURN properties(o) AS op, coalesce(s.wire_project,s.project_key) AS project
            """, uid=session_uid(ctx.tenant_id, sid), tenant=ctx.tenant_id, sid=sid, key=key,
            revision=lifecycle.current_revision(), allowed=list(ctx.allowed_projects)).single()
    if not row:
        raise MeetingError("operation not found", 404)
    op = row["op"]
    envelope = dict(companyId=ctx.tenant_id, sessionId=sid, operationId=key,
                    projectKey=row["project"], action=op["action"])
    if op.get("status") == "completed" and "result" in op:
        return dict(envelope, status="completed", result=json.loads(op["result"]))
    if op.get("status") == "failed" and op.get("safe_to_retry") is True and "result" not in op:
        return dict(envelope, status="failed", safeToRetry=True)
    raise MeetingError("operation outcome unavailable", 503)


def _record_rollback(db, ctx, sid, key, action, digest):
    # Only after explicit successful rollback, never on an ambiguous commit.
    with db.begin_transaction() as tx:
        state = _lock(tx, ctx, sid)
        if not _find(tx, state, key):
            _save(tx, state, key, action, digest, None)
        lifecycle.checkpoint()
        tx.commit()


def execute(m, ctx, sid, action, request, key, render):
    start = action == "start"
    if key is not None:
        stage = "start" if start else "apply"
        if not re.fullmatch(r"[a-f0-9]{32}-" + stage, key):
            raise MeetingError("invalid meeting operation id")
    mode = getattr(request, "transcript_mode", None)
    ref = getattr(request, "transcript_ref", None)
    if (mode or ref) and (not key or not re.fullmatch(r"room-[a-f0-9]{32}", sid)):
        raise MeetingError("paged meetings require a room session and operation id")
    if ref and getattr(request, "transcript", None) is not None:
        raise MeetingError("ambiguous transcript")
    scope = getattr(request, "evidence_scope", None)
    room = sid.lower().startswith("room-")
    if scope and not room:
        raise MeetingError("source scope requires a room", 403)
    svc = m.live_sessions()
    if not svc.driver:
        if key or room:
            raise MeetingError("operation storage unavailable", 503)
        return render(svc, None)
    payload = request.model_dump(mode="json") if request is not None else {}
    if scope is None:
        payload.pop("evidence_scope", None)  # keep pre-upgrade operation digests stable
    else:
        for field in ("trace_permissions", "authorization_revision"):
            if payload["evidence_scope"].get(field) is None:
                payload["evidence_scope"].pop(field, None)
    digest = hashlib.sha256(json.dumps(payload, sort_keys=True).encode()).hexdigest()
    jobs = []
    with svc.driver().session() as db, db.begin_transaction() as tx:
        # Never let driver retries invoke the model a second time.
        live = copy(svc)
        live.run_query = lambda query, **kw: list(tx.run(query, **kw))
        live.submit = partial(m.submit_source, live_tx=tx, live_jobs=jobs)
        if start:
            live.start(ctx, sid, request.project_key, request.title, request.started_by, mode)
        state = _lock(tx, ctx, sid)
        if start and (state["project_key"] != request.project_key.strip().upper() or
                      state.get("transcript_mode") != mode):
            raise MeetingError("live session project or transcript mode changed", 409)
        # Older cumulative sessions stored only the uppercase lookup key.
        if start and key and "wire_project" not in state:
            tx.run("MATCH (s:LiveSession {uid:$uid,tenant_id:$tenant}) SET s.wire_project=$project",
                   uid=state["uid"], tenant=ctx.tenant_id, project=request.project_key.strip()).consume()
        previous = _find(tx, state, key) if key else None
        if previous:
            op = previous["op"]
            if op["revision"] != lifecycle.current_revision():
                raise MeetingError("operation not found", 404)
            if (op["digest"] != digest or op["action"] != action or
                    op.get("status") != "completed" or "result" not in op):
                raise MeetingError("operation conflict", 409)
            return json.loads(op["result"])
        try:
            if room and action in ("assist", "wrap-up"):
                live_evidence.bind(live, tx, state, request, scope)
            if room and action == "end":
                live.open_questions = lambda *_: []
            if action == "delete":
                live.delete(ctx, sid)
                result = None
            elif start:
                result = render(live, live.view(ctx, sid))
            elif bool(state.get("transcript_mode")) != bool(ref):
                raise MeetingError("transcript mode mismatch", 409)
            elif ref:
                result = render(live, apply_pages(live, ctx, sid, state, action, request, key))
            else:
                result = render(live, None)
            if room and action == "end":
                result["nextMeeting"]["notAsked"] = []
            if scope:
                result["evidenceScopeId"] = scope.scope_id
            if key:
                _save(tx, state, key, action, digest, result)
        except Exception:
            tx.rollback()
            if key and not start:
                _record_rollback(db, ctx, sid, key, action, digest)
            raise
        lifecycle.checkpoint()
        tx.commit()
    for uid, job in jobs:
        m._enqueue(uid, job)
    return result
