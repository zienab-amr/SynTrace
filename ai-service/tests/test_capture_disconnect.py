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
