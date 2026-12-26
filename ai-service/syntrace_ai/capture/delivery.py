"""Bounded transcript submission with matching per-segment receipts."""
import asyncio

import httpx


class Rejected(Exception):
    """Permanent failure. Never include meeting data in logs."""


async def deliver(backend, room, segments, authorized):
    for i in range(0, len(segments), 50):
        batch = segments[i:i + 50]
        expected = {(s["participantIdentity"], s["sourceSegmentId"]) for s in batch}
        if len(expected) != len(batch):
            raise Rejected("duplicate local id")
        for attempt in range(3):
            if not authorized():
                raise Rejected("revoked")
            try:
                result = await backend.request("POST", f"{room.meeting}/transcript",
                                               json=dict(workerParticipantId=room.worker, segments=batch))
                break
            except httpx.HTTPStatusError as exc:
                code = exc.response.status_code
                if code not in (408, 429) and code < 500:
                    raise Rejected("backend rejected batch") from None
            except httpx.TransportError:
                pass
            if attempt == 2:
                raise Rejected("retry budget exhausted")
            await asyncio.sleep(0.2 * 2**attempt)
        for receipt in result["items"]:
            pair = (receipt["participantIdentity"], receipt["sourceSegmentId"])
            if pair not in expected:
                raise Rejected("unknown receipt")
            expected.remove(pair)
            status = receipt["status"]
            if status in ("conflict", "notAuthorized"):
                raise Rejected(status)
            seq = receipt.get("sequenceNumber")
            if status not in ("accepted", "duplicate") or type(seq) is not int or seq < 1:
                raise Rejected("invalid receipt")
        if expected:
            raise Rejected("missing receipt")
