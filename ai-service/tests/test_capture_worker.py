import asyncio
import time
from types import SimpleNamespace as Obj
from unittest.mock import AsyncMock, Mock
from uuid import uuid4

import httpx

from syntrace_ai.capture.backend import Backend, Grant, Policy
from syntrace_ai.capture.worker import Capture, supervise


def test_filtered_first_page_and_duplicate_room():
    async def exercise():
        mid = str(uuid4())
        item = dict(meetingId=mid, startedAtUtc="2026-01-01T00:00:00Z")
        def response(req):
            page = int(req.url.params["page"])
            return httpx.Response(200, json=dict(page=page, hasMore=page == 1,
                                                 items=[] if page == 1 else [item, item]))
        async with httpx.AsyncClient(base_url="http://backend", transport=httpx.MockTransport(response)) as client:
            backend = Backend(client)
            assert list(await backend.active()) == [mid]
            backend.connect = AsyncMock(return_value=mid)
            running = asyncio.Event()
            async def stay():
                running.set()
                await asyncio.Event().wait()
            task = asyncio.create_task(supervise(backend, lambda _: Obj(run=stay), interval=0.005))
            await asyncio.wait_for(running.wait(), 1)
            await asyncio.sleep(0.03)
            task.cancel()
            await asyncio.gather(task, return_exceptions=True)
            backend.connect.assert_awaited_once()
    asyncio.run(exercise())


def fixture():
    people = {}
    for name in ("guest", "employee", "denied"):
        pubs = {k: Obj(kind=k, source="mic", track=object(), muted=False, set_subscribed=Mock())
                for k in ("video", "audio")}
        people[name] = Obj(identity=name, track_publications=pubs)
    media = Obj(remote_participants=people, local_participant=Obj(identity="worker"),
                connect=AsyncMock(), disconnect=AsyncMock(), on=Mock())
    rtc = Obj(Room=lambda: media, RoomOptions=Obj, TrackKind=Obj(KIND_AUDIO="audio"),
              TrackSource=Obj(SOURCE_MICROPHONE="mic"), AudioStream=lambda *a, **kw: Obj(aclose=AsyncMock()))
    grants = {k: Grant(str(uuid4()), k, "epoch1") for k in ("employee", "guest")}
    return rtc, people, grants


def test_two_microphones_revocation_reconsent_mute_and_disconnect():
    async def exercise():
        rtc, people, grants = fixture()
        live = {}
        async def transcribe(backend, room, grant, stream, valid, offset, closing):
            live[grant.identity] = valid
            await asyncio.Event().wait()
        cap = Capture(None, None, rtc, transcribe)
        def policy():
            return Policy(dict(grants), 1, time.monotonic(), time.monotonic()+2)
        cap.reconcile(policy())
        await asyncio.sleep(0)
        assert set(live) == {"guest", "employee"}
        assert all(check() for check in live.values())
        for person in people.values():
            person.track_publications["video"].set_subscribed.assert_not_called()
        people["denied"].track_publications["audio"].set_subscribed.assert_not_called()
        old = live["guest"]
        guest = grants.pop("guest")
        cap.reconcile(policy())
        assert not old() and live["employee"]()
        grants["guest"] = Grant(guest.participant, guest.identity, "epoch2")
        cap.reconcile(policy())
        await asyncio.sleep(0)
        assert live["guest"]() and not old()
        prior = live["guest"]
        person = people["guest"]
        person.track_publications["audio"].track = object()
        cap.reconcile(policy())
        assert not prior()
        cap.reconcile(policy())
        await asyncio.sleep(0)
        assert live["guest"]() and not prior()
        cap.muted(person, person.track_publications["audio"])
        assert not live["guest"]()
        cap.removed(people["employee"])
        assert not live["employee"]()
        cap.stop()
        await asyncio.gather(*cap.pending, return_exceptions=True)
    asyncio.run(exercise())


def test_policy_scope_expiry_and_connection_recovery():
    async def exercise():
        rtc, people, grants = fixture()
        cap = Capture(None, None, rtc, lambda *a: asyncio.Event().wait())
        policy = Policy(grants, 1, time.monotonic(), time.monotonic()+2)
        cap.reconcile(policy)
        cap.pause()
        cap.reconcile(policy)
        assert not cap.slots
        cap.resume()
        cap.reconcile(policy)
        assert len(cap.slots) == 2
        cap.reconcile(Policy(grants, 1, time.monotonic(), time.monotonic()-1))
        assert not cap.slots
        await asyncio.gather(*cap.pending, return_exceptions=True)
    asyncio.run(exercise())


def test_manual_subscription_stops_on_policy_error():
    async def exercise():
        rtc, people, grants = fixture()
        backend = Obj(policy=AsyncMock(side_effect=[
            Policy(grants, 1, time.monotonic(), time.monotonic()+2), TimeoutError()]))
        cap = Capture(backend, Obj(identity="worker", server="wss://local", token="fake"), rtc,
                      lambda *args: asyncio.Event().wait())
        job = asyncio.create_task(cap.run())
        try:
            for _ in range(100):
                if backend.policy.await_count == 2:
                    break
                await asyncio.sleep(.01)
            assert backend.policy.await_count == 2 and not cap.slots
            assert cap.media.connect.call_args.kwargs["options"].auto_subscribe is False
            people["guest"].track_publications["audio"].set_subscribed.assert_called_with(False)
        finally:
            job.cancel()
            await asyncio.gather(job, return_exceptions=True)
        cap.media.disconnect.assert_awaited_once()
    asyncio.run(exercise())
