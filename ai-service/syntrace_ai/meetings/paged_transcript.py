"""Read only the immutable range assigned to the current backend operation."""
import os
import re
from collections import deque
from typing import Literal
from uuid import UUID

import requests
from pydantic import BaseModel, ConfigDict, Field
from pydantic.alias_generators import to_camel

from syntrace_ai import lifecycle
from syntrace_ai.meetings.errors import MeetingError
from syntrace_ai.meetings.session import CONTEXT_LINES, NEW_CHARS, WRAP_UP_CHARS
from syntrace_ai.meetings.text import mask_sensitive

_ORIGIN = re.compile(r"https?://(?:backend|localhost|127\.0\.0\.1|\[::1\])(?::[0-9]{1,5})?")
_INVALID = "invalid meeting transcript page"


class TranscriptRef(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, extra="forbid")
    mode: Literal["paged-v1"]
    meeting_id: UUID
    after_sequence: int = Field(strict=True, ge=0, le=2**63-1)
    through_sequence: int = Field(strict=True, ge=0, le=2**63-1)


def _lines(ref, sid, key, segment_ids=None):
    base = os.getenv("KNOWLEDGE_API_URL", "").rstrip("/")
    secret = os.getenv("AI_API_KEY")
    if not secret or not _ORIGIN.fullmatch(base):
        raise MeetingError("internal backend unavailable", 503)
    url = f"{base}/api/internal/meetings/{ref.meeting_id}/analysis/transcript"
    headers = {"X-Internal-Api-Key": secret, "X-Meeting-Operation-Id": key}
    after, through = ref.after_sequence, ref.through_sequence
    expected = dict(meetingId=str(ref.meeting_id), sessionId=sid, operationId=key,
                    fromAfterSequence=after, throughSequence=through)
    seen = set()
    with requests.Session() as client:
        client.trust_env = False
        while True:
            lifecycle.checkpoint()
            response = client.get(url, headers=headers, params=dict(sessionId=sid, after=after, take=16),
                                  timeout=(2, 8), allow_redirects=False)
            if response.status_code != 200 or len(response.content) > 1024 * 1024:
                raise MeetingError("transcript unavailable", 503)
            page = response.json()
            if not isinstance(page, dict) or any(type(page.get(k)) is not type(v) or page[k] != v
                                                 for k, v in expected.items()):
                raise MeetingError(_INVALID, 503)
            items = page.get("items")
            if not isinstance(items, list) or len(items) != min(16, through - after):
                raise MeetingError(_INVALID, 503)
            for row in items:
                after += 1
                if (not isinstance(row, dict) or type(row.get("sequenceNumber")) is not int
                        or row["sequenceNumber"] != after):
                    raise MeetingError(_INVALID, 503)
                segment = UUID(row["segmentId"])
                name, text = row["displayName"], row["text"]
                if (not segment.int or segment in seen or not isinstance(name, str) or len(name) > 1000
                        or not isinstance(text, str) or not text.strip() or len(text) > 4000):
                    raise MeetingError(_INVALID, 503)
                seen.add(segment)
                if segment_ids is not None:
                    segment_ids.append(str(segment))
                yield mask_sensitive(" ".join(name.split()) + ": " + " ".join(text.split()))
            if (type(page.get("nextAfter")) is not int or page["nextAfter"] != after or
                    page.get("hasMore") is not (after < through)):
                raise MeetingError(_INVALID, 503)
            if after == through:
                break


def _chunks(lines, budget, numbered=False):
    batch, size = [], 0
    for line in lines:
        cost = len(line) + (22 if numbered else 1)
        if batch and size + cost > budget:
            yield batch
            batch, size = [], 0
        batch.append(line)
        size += cost
    if batch:
        yield batch


def apply_pages(live, ctx, sid, state, action, request, key):
    ref = request.transcript_ref
    after, through = ref.after_sequence, ref.through_sequence
    cursor = state.get("processed", 0)
    question = getattr(request, "question", None)
    dismiss = getattr(request, "dismiss", [])
    automatic = action == "assist" and not question and not dismiss
    if question is not None and (not question.strip() or dismiss):
        raise MeetingError("invalid interactive request")
    if (state["status"] != "live" or not ref.meeting_id.int or after > through or
            state.get("meeting_id", str(ref.meeting_id)) != str(ref.meeting_id) or
            after != (cursor if automatic else 0) or
            (not automatic and action != "end" and through != cursor) or through < cursor):
        raise MeetingError("meeting transcript range conflict", 409)
    segment_ids = [] if action == "end" else None
    lines = _lines(ref, sid, key, segment_ids)
    found, answer = [], None
    if action == "end":
        from syntrace_ai.meetings.meeting_notes import MAX_PAGED_CHARS
        final, size = [], 0
        for line in lines:
            size += len(line) + bool(final)
            if size > MAX_PAGED_CHARS:
                raise MeetingError("final transcript exceeds meeting source limit", 413)
            final.append(line)
        result = live.end(ctx, sid, "\n".join(final), request.meeting_date, request.created_by,
                          segment_ids=segment_ids, capture_incomplete=request.capture_incomplete)
        result["transcriptThroughSequence"] = through
    else:
        context, recent, size = [], deque(), 0
        wrap = action == "wrap-up"
        for batch in _chunks(lines, WRAP_UP_CHARS if wrap else NEW_CHARS, wrap):
            text = "\n".join(batch)
            if wrap:
                found.extend(live.wrap_up(ctx, sid, text, offset=after)["suggestions"])
            elif automatic:
                part = live.assist(ctx, sid, text, offset=after, context=context)
                found.extend(part["suggestions"])
                context = (context + batch)[-CONTEXT_LINES:]
            elif question:
                for line in batch:
                    recent.append(line)
                    size += len(line) + 1
                    while size > NEW_CHARS:
                        size -= len(recent.popleft()) + 1
            after += len(batch)
        if question:
            # As in cumulative mode, answer once from the latest window.
            part = live.assist(ctx, sid, "\n".join(recent), question, offset=through - len(recent))
            answer, found = part["answer"], part["suggestions"]
        if dismiss:
            live.assist(ctx, sid, "", dismiss=dismiss, offset=through)
        result = dict(answer=answer, suggestions=found, lines_seen=through, processedThroughSequence=through)
    live.run_query("""
        MATCH (s:LiveSession {uid:$uid,tenant_id:$tenant})
        SET s.meeting_id=$meeting,s.processed=$cursor,s.lines_seen=$through,s.transcript_through=$final
        """, uid=state["uid"], tenant=ctx.tenant_id, meeting=str(ref.meeting_id),
        cursor=through if automatic else cursor, through=through, final=through if action == "end" else None)
    return result
