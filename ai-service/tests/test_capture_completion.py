import asyncio
import json
import time
from types import SimpleNamespace as Obj
from unittest.mock import AsyncMock
from uuid import uuid4

import httpx
import pytest

from test_capture_worker import fixture
from syntrace_ai.capture.backend import Backend, Policy
from syntrace_ai.capture.recovery import Journal
from syntrace_ai.capture.worker import Capture, Drain


def test_restart_unknown_is_incomplete_and_timeout_replays_same_claim(tmp_path):
    async def check():
        path = tmp_path / "journal.db"
        room = Obj(meeting=str(uuid4()), worker=str(uuid4()))
        journal = Journal(path)
        assert not journal.start(room)
        journal.db.close()
        journal = Journal(path)
        backend = Obj(complete=AsyncMock(side_effect=[httpx.ReadTimeout("lab"), True]))
        await journal.pump(backend, {room.meeting}, {})
        backend.complete.assert_not_called()
        assert journal.start(room)
        await journal.pump(backend, {}, {})
        backend.complete.assert_awaited_once_with(room.meeting, room.worker, False)
        journal.db.close()
        journal = Journal(path)
        journal.db.execute("UPDATE capture SET due=0")
        await journal.pump(backend, {}, {})
        await journal.pump(backend, {}, {})
        assert backend.complete.await_count == 2
        assert backend.complete.await_args_list[0] == backend.complete.await_args_list[1]
        journal.db.close()
    asyncio.run(check())


def test_completion_defers_until_ended_and_keeps_first_result(tmp_path):
    async def check():
        room = Obj(meeting=str(uuid4()), worker=str(uuid4()))
        journal = Journal(tmp_path / "state")
        journal.start(room)
        journal.finish(room.meeting, True)
        journal.finish(room.meeting, False)
        calls = []
        def handle(request):
            assert request.url.path.endswith("/capture/complete")
            calls.append(json.loads(request.content))
            if len(calls) == 1:
                return httpx.Response(409)
            return httpx.Response(200, json=dict(meetingId=room.meeting, transcriptSequence=5,
                                  sealedAtUtc="2026-05-01T00:00:00Z", captureIncomplete=False))
        async with httpx.AsyncClient(base_url="http://backend", transport=httpx.MockTransport(handle)) as client:
            backend = Backend(client)
            await journal.pump(backend, {}, {})
            journal.db.execute("UPDATE capture SET due=0")
            await journal.pump(backend, {}, {})
            await journal.pump(backend, {}, {})
        assert calls == [dict(workerParticipantId=room.worker, fullyFlushed=True)] * 2
        journal.db.close()
    asyncio.run(check())


@pytest.mark.parametrize("outcome", ["ok", "revoked", "lost", "denied"])
def test_drain_rechecks_epoch_before_finishing_each_speaker(outcome):
    async def check():
        rtc, _, grants = fixture()
        old = Policy(dict(grants), 10, time.monotonic(), time.monotonic()+2)
        if outcome == "revoked":
            grants.pop("guest")
        fresh = Policy(grants, 11, time.monotonic(), time.monotonic()+2, 10000)
        backend = Obj(policy=AsyncMock(return_value=fresh))
        if outcome == "denied":
            backend.policy.side_effect = TimeoutError()
        sent = []
        async def transcribe(api, room, grant, stream, authorized, offset, closing):
            await closing.wait()
            assert closing.cutoff == 10000 and authorized()
            sent.append(grant.identity)
            return outcome != "lost"
        cap = Capture(backend, None, rtc, transcribe)
        cap.reconcile(old)
        await asyncio.sleep(0)
        assert await cap.drain() is (outcome == "ok")
        if outcome == "revoked":
            assert sent == ["employee"]
        if outcome == "denied":
            assert not sent
        cap.stop()
        await asyncio.gather(*cap.pending, return_exceptions=True)
    asyncio.run(check())


def test_provider_finishes_after_last_receipt():
    pytest.importorskip("websockets.asyncio.client")
    from syntrace_ai.capture.speech import Soniox
    from test_capture_speech import ROOM, GUEST, receipt

    async def exercise():
        closing = Drain()
        events = []
        eos = asyncio.Event()
        class Socket:
            async def __aenter__(self):
                return self
            async def __aexit__(self, *args):
                pass
            async def send(self, value):
                if isinstance(value, bytes):
                    closing.cutoff = 15100
                    closing.set()
                elif value == "":
                    events.append("EOS")
                    eos.set()
            async def recv(self):
                await eos.wait()
                return json.dumps(dict(finished=True, tokens=[
                    dict(text="آخر كلمة", start_ms=0, end_ms=100, is_final=True)]))

        async def frames():
            yield Obj(frame=Obj(data=bytes(3200)))
            await asyncio.Event().wait()
        async def request(method, path, *, json):
            segment, = json["segments"]
            assert segment["text"] == "آخر كلمة"
            events.append("receipt")
            return dict(items=[receipt(segment, "duplicate")])
        speech = Soniox("lab", "lab", socket=lambda *a, **kw: Socket())
        ok = await speech(Obj(request=request), ROOM, GUEST, frames(), lambda: True, lambda: 15100, closing)
        assert ok is True and events == ["EOS", "receipt"]
    asyncio.run(asyncio.wait_for(exercise(), 4))


def test_rate_limit_reuses_one_segment_and_honors_budget():
    from syntrace_ai.capture.delivery import deliver, Rejected
    row = dict(participantIdentity="guest", sourceSegmentId="stable")
    response = httpx.Response(429, request=httpx.Request("POST", "http://backend"))
    post = AsyncMock(side_effect=httpx.HTTPStatusError("limited", request=response.request, response=response))
    with pytest.raises(Rejected, match="budget"):
        asyncio.run(deliver(Obj(request=post), Obj(meeting="room", worker="worker"), [row], lambda: True))
    assert post.await_count == 3
    assert all(call.kwargs["json"]["segments"] == [row] for call in post.await_args_list)


def test_long_stream_bounded_timeline():
    pytest.importorskip("websockets.asyncio.client")
    from syntrace_ai.capture.speech import Timeline
    clock = Timeline()
    frame = bytes(3200)
    for i in range(72000):
        clock.append(frame, (i+1)*100 + 7000)
    assert len(clock.frames) == 6000
    assert clock.at(7199900) == 7206900


def test_ending_does_not_cancel_capture_before_drain(tmp_path):
    from syntrace_ai.capture.worker import supervise

    async def check():
        journal = Journal(tmp_path / "state")
        stop = asyncio.Event()
        ending = asyncio.Event()
        room = Obj(meeting="test", worker="worker")
        order = []
        async def discover():
            if not order:
                order.append("active")
                return {"test": 1}
            ending.set()
            return {}
        async def finish():
            await ending.wait()
            await asyncio.sleep(.015)
            order.append("drained")
            return True
        async def complete(mid, worker, ok):
            assert ok and mid == "test" and worker == "worker"
            order.append("completed")
            stop.set()
            return False
        backend = Obj(active=discover, connect=AsyncMock(return_value=room), complete=complete)
        await asyncio.wait_for(supervise(backend, lambda _: Obj(run=finish), interval=.005,
                                         journal=journal, stop=stop), 2)
        assert order == ["active", "drained", "completed"]
        journal.db.close()
    asyncio.run(check())


def test_removal_wait_does_not_consume_delivery_retries(tmp_path, monkeypatch):
    async def check():
        clock = Obj(now=1000)
        monkeypatch.setattr("syntrace_ai.capture.recovery.time", Obj(time=lambda: clock.now))
        path = tmp_path / "state"
        room = Obj(meeting=str(uuid4()), worker=str(uuid4()))
        backend = Obj(complete=AsyncMock(side_effect=[TimeoutError(), True]))
        journal = Journal(path)
        journal.start(room)
        journal.finish(room.meeting, False)
        clock.now += 600
        await journal.pump(backend, {room.meeting: True}, {})
        backend.complete.assert_not_called()
        await journal.pump(backend, {}, {})
        assert journal.pending(room.meeting)
        journal.db.close()
        journal = Journal(path)
        await journal.pump(backend, {}, {})
        assert backend.complete.await_count == 1
        clock.now += 2
        await journal.pump(backend, {}, {})
        assert not journal.pending(room.meeting)
        assert backend.complete.await_count == 2
        backend.complete.assert_awaited_with(room.meeting, room.worker, False)
        journal.db.close()
    asyncio.run(check())
