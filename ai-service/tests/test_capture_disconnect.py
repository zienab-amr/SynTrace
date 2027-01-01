"""Synthetic media only. Assert the consent boundary while policy I/O is pending."""
import asyncio
import time
from types import SimpleNamespace as Obj
from unittest.mock import AsyncMock

import httpx
import pytest

from test_capture_worker import fixture
from syntrace_ai.capture.backend import Grant, Policy
from syntrace_ai.capture.worker import Capture, supervise


def room_fixture():
    rtc, people, _ = fixture()
    rtc.DisconnectReason = Obj(PARTICIPANT_REMOVED=4, DUPLICATE_IDENTITY=2, ROOM_CLOSED=10, ROOM_DELETED=5)
    grant = Grant("id", "guest", "1970-01-01T00:00:01Z")
    policy = Policy({"guest": grant}, 10, time.monotonic(), time.monotonic()+2)
    room = Obj(identity="worker", server="wss://local", token="fake", started=0)
    return rtc, people, policy, room


@pytest.mark.parametrize("reason", [4, 2, 0])
def test_disconnect_cancels_pending_pcm_before_policy_returns(reason):
    pytest.importorskip("websockets.asyncio.client")
    from syntrace_ai.capture.speech import Soniox

    async def check():
        rtc, people, policy, room = room_fixture()
        queued, release, reply = asyncio.Event(), asyncio.Event(), asyncio.Event()
        sent, callbacks = [], {}

        class Socket:
            async def __aenter__(self):
                await release.wait()
                return self

            async def __aexit__(self, *args):
                pass

            async def send(self, data):
                sent.append(type(data).__name__)

            async def recv(self):
                await asyncio.Future()

        async def frames():
            yield Obj(frame=Obj(data=bytes(640)))
            queued.set()
            await asyncio.Future()

        async def fetch(_):
            if queued.is_set():
                await reply.wait()
            return policy

        rtc.AudioStream = lambda *args, **kw: frames()
        speech = Soniox("synthetic", "test", socket=lambda *args, **kw: Socket())
        cap = Capture(Obj(policy=fetch), room, rtc, speech)
        cap.media.on = lambda event, cb: callbacks.update({event: cb})
        job = asyncio.create_task(cap.run())
        try:
            await asyncio.wait_for(queued.wait(), 1)
            grant, pub, track, reader = cap.slots["guest"]
            callbacks["disconnected"](reason)
            still_allowed = cap.valid(grant, pub, track)
            release.set()
            await asyncio.sleep(.02)
            assert not sent
            assert not still_allowed and reader.done()
            pub.set_subscribed.assert_called_with(False)
        finally:
            reply.set()
            await asyncio.wait_for(job, 1)
    asyncio.run(check())


def test_normal_room_close_requires_drain_policy_before_flush():
    async def check():
        rtc, _, policy, room = room_fixture()
        cutoff = 10000
        ready, allowed = asyncio.Event(), asyncio.Event()
        sent = []
        callbacks = {}

        async def transcribe(api, room, grant, stream, authorized, offset, closing):
            ready.set()
            await closing.wait()
            if authorized():
                sent.append(closing.cutoff)
            return True

        async def fetch(_, drain=False):
            if drain:
                await allowed.wait()
                return Policy(policy.grants, 11, time.monotonic(), time.monotonic()+2, cutoff)
            if ready.is_set():
                httpx.Response(409, request=httpx.Request("GET", "http://backend")).raise_for_status()
            return policy

        cap = Capture(Obj(policy=fetch), room, rtc, transcribe)
        cap.media.on = lambda event, cb: callbacks.update({event: cb})
        job = asyncio.create_task(cap.run())
        await asyncio.wait_for(ready.wait(), 1)
        callbacks["disconnected"](rtc.DisconnectReason.ROOM_CLOSED)
        frozen = not cap.closing.ready.is_set()
        allowed.set()
        assert await asyncio.wait_for(job, 1) is True
        assert frozen and sent == [cutoff]
    asyncio.run(check())


def test_kick_cannot_restart_from_next_discovery():
    async def check():
        rtc, _, policy, room = room_fixture()
        stop = asyncio.Event()
        calls = 0

        async def active():
            nonlocal calls
            calls += 1
            if calls == 4:
                stop.set()
            return {"meeting": 0}

        api = Obj(active=active, connect=AsyncMock(return_value=room))
        def factory(r):
            cap = Capture(api, r, rtc, None)
            async def run():
                cap.offline(rtc.DisconnectReason.PARTICIPANT_REMOVED)
            cap.run = run
            return cap
        await asyncio.wait_for(supervise(api, factory, interval=.01, stop=stop), 1)
        api.connect.assert_awaited_once()
    asyncio.run(check())


def test_ownership_loss_cancels_capture_and_conflict_never_starts():
    pytest.importorskip("websockets.asyncio.client")
    from syntrace_ai.capture.__main__ import run_owned

    async def check():
        started, cancelled = asyncio.Event(), asyncio.Event()
        closed = asyncio.get_running_loop().create_future()
        channel = Obj(closed=lambda: closed, declare_queue=AsyncMock(side_effect=RuntimeError("busy")))

        async def capture():
            started.set()
            try:
                await asyncio.Event().wait()
            finally:
                cancelled.set()

        with pytest.raises(RuntimeError, match="busy"):
            await run_owned(channel, capture)
        assert not started.is_set()
        channel.declare_queue.side_effect = None
        task = asyncio.create_task(run_owned(channel, capture))
        await asyncio.wait_for(started.wait(), 1)
        assert channel.declare_queue.call_args.kwargs["exclusive"]
        closed.set_result(True)
        with pytest.raises(RuntimeError, match="ownership lost"):
            await asyncio.wait_for(task, 1)
        assert cancelled.is_set()
    asyncio.run(check())


@pytest.mark.parametrize("reason", [4, 2, 0])
def test_restart_respects_removal_but_retries_transport_loss(tmp_path, reason):
    from syntrace_ai.capture.recovery import Journal

    async def check():
        rtc, _, _, room = room_fixture()
        room.meeting, room.worker = "meeting", "worker"
        api = Obj(connect=AsyncMock(return_value=room), complete=AsyncMock(return_value=True))
        for _ in range(2):
            stop = asyncio.Event()
            journal = Journal(tmp_path / "completion.db")
            calls = 0

            async def active():
                nonlocal calls
                calls += 1
                if calls == 2:
                    stop.set()
                return {"meeting": 0}

            def factory(r):
                cap = Capture(api, r, rtc, None)

                async def run():
                    cap.offline(reason)
                cap.run = run
                return cap

            api.active = active
            try:
                await asyncio.wait_for(supervise(api, factory, interval=.01, journal=journal, stop=stop), 1)
                api.complete.assert_not_awaited()
            finally:
                journal.db.close()
        assert api.connect.await_count == (2 if reason == 0 else 1)
        journal = Journal(tmp_path / "completion.db")
        try:
            await journal.pump(api, {}, {})
            api.complete.assert_awaited_once_with("meeting", "worker", False)
        finally:
            journal.db.close()
    asyncio.run(check())


def test_active_completions_do_not_starve_ended_room(tmp_path):
    from syntrace_ai.capture.recovery import Journal

    journal = Journal(tmp_path / "completion.db")
    try:
        for i in range(17):
            journal.start(Obj(meeting=str(i), worker="worker"))
            journal.finish(str(i), False)
        api = Obj(complete=AsyncMock(return_value=True))
        asyncio.run(journal.pump(api, {str(i) for i in range(16)}, {}))
        api.complete.assert_awaited_once_with("16", "worker", False)
    finally:
        journal.db.close()


@pytest.mark.parametrize("first", ["unsubscribe", "departure", "eof", "disconnect"])
@pytest.mark.parametrize("ending", [True, False])
def test_sfu_teardown_cannot_lose_a_permitted_final_or_flush_an_active_departure(first, ending):
    from dataclasses import replace
    from syntrace_ai.capture.routing import Router

    async def check():
        rtc, people, policy, room = room_fixture()
        ready, eof, release = asyncio.Event(), asyncio.Event(), asyncio.Event()
        callbacks, finals = {}, []

        async def audio():
            ready.set()
            yield Obj(frame=Obj(data=bytes(320)))
            await eof.wait()

        async def fetch(_, drain=False):
            if drain:
                await release.wait()
                return replace(policy, cutoff=11000)
            if ready.is_set() and ending:
                httpx.Response(409, request=httpx.Request("GET", "http://backend")).raise_for_status()
            return policy

        async def recognize(packets, emit, allowed):
            async for _ in packets:
                ready.set()
            if allowed():
                finals.append("accepted")

        rtc.AudioStream = lambda *a, **kw: audio()
        cap = Capture(Obj(policy=fetch), room, rtc, Router({"test": Obj(run=recognize)}))
        cap.media.on = lambda event, cb: callbacks.update({event: cb})
        job = asyncio.create_task(cap.run())
        try:
            await asyncio.wait_for(ready.wait(), 1)
            grant, publication, track, reader = cap.slots["guest"]
            if first == "disconnect":
                callbacks["disconnected"](rtc.DisconnectReason.ROOM_DELETED)
            elif first == "eof":
                eof.set()
                await asyncio.sleep(0)
            elif first == "departure":
                callbacks["participant_disconnected"](people["guest"])
            else:
                callbacks["track_unsubscribed"](track, publication, people["guest"])
            if ending:
                callbacks["disconnected"](rtc.DisconnectReason.ROOM_DELETED)
                publication.track = None
                callbacks["track_unsubscribed"](track, publication, people["guest"])
                callbacks["participant_disconnected"](people["guest"])
                eof.set()
                await asyncio.sleep(.01)
                assert not cap.closing.ready.is_set() and not finals
                release.set()
                assert await asyncio.wait_for(job, 1) is True
                assert finals == ["accepted"]
            else:
                await asyncio.sleep(.04)
                assert not finals and reader.done()
        finally:
            cap.stop()
            release.set()
            await asyncio.wait_for(job, 1)

    asyncio.run(check())


def test_release_only_pcm_confirmed_inside_backend_cutoff():
    from syntrace_ai.capture.worker import Drain

    async def exercise():
        drain = Drain()
        drain.confirm(1000)
        assert await drain.within_policy(1000)
        before = asyncio.create_task(drain.within_policy(1010))
        late = asyncio.create_task(drain.within_policy(1030))
        await asyncio.sleep(0)
        assert not before.done() and not late.done()
        drain.confirm(1010)
        assert await asyncio.wait_for(before, 1)
        assert not late.done()
        drain.cutoff = 1020
        drain.set()
        drain.confirm(drain.cutoff)
        assert not await asyncio.wait_for(late, 1)
        assert await drain.within_policy(1020)
    asyncio.run(exercise())


@pytest.mark.parametrize("revoke", [False, True])
def test_concurrent_drain_serializes_sql_writes_and_rechecks_waiting_speaker(revoke):
    from syntrace_ai.capture.routing import Router
    from syntrace_ai.capture.worker import Drain
    from test_capture_speech import ROOM, GUEST, receipt

    async def exercise():
        first, second, release = (asyncio.Event() for _ in range(3))
        saved = []
        closing = Drain()
        closing.cutoff = 6000
        closing.set()
        valid = [True, True]

        async def request(method, path, json):
            row, = json["segments"]
            saved.append(row["text"])
            first.set()
            await release.wait()
            return {"items": [receipt(row, "accepted")]}

        async def silent():
            if False:
                yield None

        async def mic(i):
            async def recognize(packets, emit, allowed):
                async for _ in packets:
                    raise AssertionError("Expected only a final result")
                if i:
                    second.set()
                await emit(2000, 4000, str(i), "en")
            return await Router({"test": Obj(run=recognize)})(
                Obj(request=request), ROOM, Grant(str(i), str(i), GUEST.consent), silent(),
                lambda: valid[i], lambda: 5000, closing)

        a = asyncio.create_task(mic(0))
        await first.wait()
        b = asyncio.create_task(mic(1))
        await second.wait()
        assert saved == ["0"]
        valid[1] = not revoke
        release.set()
        assert await a
        assert await b is (not revoke)
        assert saved == (["0"] if revoke else ["0", "1"])

    asyncio.run(asyncio.wait_for(exercise(), 2))
