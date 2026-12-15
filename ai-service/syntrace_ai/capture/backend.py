"""Trusted backend only. Never send an internal credential to a media or STT host."""
import re
import time
from dataclasses import dataclass, field
from datetime import datetime
from uuid import UUID


def instant(value):
    dt = datetime.fromisoformat(value)
    if dt.tzinfo is None:
        raise ValueError("missing time zone")
    return dt.timestamp()


def identifier(value):
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9_.:-]{1,200}", value):
        raise ValueError("invalid identity")
    return value


def guid(value):
    if not isinstance(value, str) or not UUID(value).int:
        raise ValueError("invalid id")
    return str(UUID(value))


@dataclass(frozen=True)
class Room:
    meeting: str
    started: float
    worker: str
    identity: str
    server: str = field(repr=False)
    token: str = field(repr=False)


@dataclass(frozen=True)
class Grant:
    participant: str
    identity: str
    consent: str  # exact .NET timestamp including the seventh fractional digit


@dataclass(frozen=True)
class Policy:
    grants: dict
    checked: float
    sampled: float
    expires: float
    cutoff: int | None = None

    def offset(self):
        return int(1000 * (self.checked + time.monotonic() - self.sampled))


class Backend:
    def __init__(self, client):
        self.client = client

    async def request(self, method, path, **kwargs):
        response = await self.client.request(method, "/api/internal/meetings/" + path,
                                             follow_redirects=False, **kwargs)
        response.raise_for_status()
        return response.json()

    async def active(self):
        rooms = {}
        for page in range(1, 10001):
            data = await self.request("GET", f"active?page={page}&pageSize=50")
            if (data["page"] != page or not isinstance(data["hasMore"], bool)
                    or not isinstance(data["items"], list) or len(data["items"]) > 50):
                raise ValueError("invalid discovery page")
            for row in data["items"]:
                rooms[guid(row["meetingId"])] = instant(row["startedAtUtc"])
            if not data["hasMore"]:
                return rooms
            # Host permissions are filtered after pagination. An empty page
            # can be followed by authorized rooms.
        raise ValueError("incomplete discovery")

    async def connect(self, meeting, started):
        data = await self.request("POST", f"{meeting}/capture/connect")
        url = data["serverUrl"]
        if (guid(data["meetingId"]) != meeting or instant(data["startedAtUtc"]) != started
                or not data["participantToken"] or not url.startswith(("wss://", "ws://"))
                or instant(data["expiresAt"]) <= time.time()):
            raise ValueError("invalid worker connection")
        return Room(meeting, started, guid(data["workerParticipantId"]),
                    identifier(data["participantIdentity"]), url, data["participantToken"])

    async def policy(self, room, *, drain=False):
        before = time.monotonic()
        route = "drain-policy" if drain else "policy"
        data = await self.request("GET", f"{room.meeting}/capture/{route}", timeout=1.0)
        now = time.monotonic()
        checked = instant(data["checkedAtUtc"])
        if (guid(data["meetingId"]) != room.meeting or instant(data["startedAtUtc"]) != room.started
                or checked < room.started or now - before >= 1.5
                or abs(time.time() - checked) > 3 or not isinstance(data["speakers"], list)):
            raise ValueError("invalid or stale policy")
        grants = {}
        for row in data["speakers"]:
            grant = Grant(guid(row["participantId"]), identifier(row["participantIdentity"]), row["consentAtUtc"])
            if (instant(grant.consent) > checked or grant.identity in grants or grant.identity == room.identity):
                raise ValueError("invalid speaker policy")
            grants[grant.identity] = grant
        age = max(0, time.time() - checked)
        expiry = min(before + 2.0, now + 2.0 - age)
        if expiry <= now:
            raise ValueError("expired capture policy")
        cutoff = None
        if drain:
            stop = instant(data["captureStopAtUtc"])
            if not room.started <= stop <= checked:
                raise ValueError("invalid drain cutoff")
            cutoff = int((stop - room.started) * 1000)
        return Policy(grants, checked - room.started, now, expiry, cutoff)

    async def complete(self, meeting, worker, flushed):
        data = await self.request("POST", f"{meeting}/capture/complete",
                                  json=dict(workerParticipantId=worker, fullyFlushed=flushed))
        if (guid(data["meetingId"]) != meeting or type(data["transcriptSequence"]) is not int
                or data["transcriptSequence"] < 0 or type(data["captureIncomplete"]) is not bool):
            raise ValueError("invalid completion receipt")
        instant(data["sealedAtUtc"])
        return data["captureIncomplete"]
