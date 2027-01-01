"""Check authenticated SignalR events against the actual SQL-backed meeting state."""
import asyncio
import json
import os
import sys
import time
from contextlib import asynccontextmanager

import httpx
from websockets.asyncio.client import connect

BASE = "http://127.0.0.1:18993"
HUB = "ws://127.0.0.1:18993/hubs/project-status"
FIELDS = {"meetingId", "transcriptSequence", "analyzedSequence", "isBusy", "meetingStatus", "processingStatus"}


async def login(client, name):
    res = await client.post("/lab/login", json={"email": f"{name}@meeting.invalid",
                                               "password": os.environ[f"LAB_{name.upper()}_PASS"]})
    print("LAB login", name, res.status_code, flush=True)
    if res.status_code != 200:
        raise RuntimeError("Unable to sign in")
    body = res.json()
    return {"Authorization": "Bearer " + body["accessToken"]}, body["refreshToken"]


@asynccontextmanager
async def watch(headers, mid, denied=False):
    async with connect(HUB, additional_headers=headers, open_timeout=10, close_timeout=3, proxy=None) as sock:
        pending = []

        async def receive():
            while not pending:
                packet = await sock.recv()
                pending.extend(json.loads(value) for value in packet.split("\x1e") if value)
            return pending.pop(0)

        async def send(data):
            await sock.send(json.dumps(data) + "\x1e")

        async def event(status, sequence=0):
            async with asyncio.timeout(12):
                while True:
                    frame = await receive()
                    if frame.get("type") == 6:
                        continue
                    assert frame["type"] == 1 and frame["target"] == "meetingRoomChanged"
                    row, = frame["arguments"]
                    assert set(row) == FIELDS and row["meetingId"] == mid
                    if row["meetingStatus"] == status and row["analyzedSequence"] >= sequence and not row["isBusy"]:
                        return row

        async with asyncio.timeout(12):
            await send(dict(protocol="json", version=1))
            assert await receive() == {}
            await send(dict(type=1, invocationId="1", target="WatchMeeting", arguments=[mid]))
            early = []
            while True:
                frame = await receive()
                if frame.get("type") == 3:
                    assert frame["invocationId"] == "1" and bool(frame.get("error")) == denied
                    if denied:
                        assert "unavailable" in frame["error"].lower() and not early
                    break
                early.append(frame)
            pending[:0] = early
        async def keepalive():
            while True:
                await asyncio.sleep(8)
                await send({"type": 6})

        task = asyncio.create_task(keepalive())
        try:
            yield event
        finally:
            task.cancel()
            await asyncio.gather(task, return_exceptions=True)


async def main():
    async with httpx.AsyncClient(base_url=BASE, timeout=30, trust_env=False) as client:
        host, refresh = await login(client, "host")
        peer, _ = await login(client, "member")
        started = await client.post("/lab/start", headers=host)
        print("LAB start", started.status_code, flush=True)
        mid = started.raise_for_status().json()["id"]
        path = "/lab/state/" + mid
        assert (await client.get(path)).status_code == 401
        assert (await client.get(path, headers=peer)).status_code in (403, 404)
        async with watch(peer, mid, denied=True):
            print("LAB participant denied private state and subscription", flush=True)
        async with watch(host, mid) as event:
            await event("Active")
            print("LAB host active", flush=True)
        async with watch(host, mid) as event:
            await event("Active")
            start = time.monotonic()
            (await client.post("/lab/end/" + mid, headers=host)).raise_for_status()
            await event("Ended")
            state = (await client.get(path, headers=host)).raise_for_status().json()
            assert state["meetingStatus"] == "Ended"
            print("LAB reconnected and observed end ms", round(1000 * (time.monotonic() - start)), flush=True)
            (await client.post("/lab/logout", json={"refreshToken": refresh}, headers=host)).raise_for_status()
            assert (await client.get(path, headers=host)).status_code == 401
            print("LAB signed out and stale session rejected", flush=True)


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except Exception as exc:
        import traceback
        print("LAB failure", type(exc).__name__, [(x.name, x.lineno) for x in traceback.extract_tb(exc.__traceback__)
              if x.filename.endswith("realtime.py")], flush=True)
        sys.exit(1)
