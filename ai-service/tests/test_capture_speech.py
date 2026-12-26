import asyncio
import json
from types import SimpleNamespace as Obj
from unittest.mock import AsyncMock

import httpx
import pytest

pytest.importorskip("websockets.asyncio.client", reason="install requirements-capture.txt")

from syntrace_ai.capture.backend import Grant
from syntrace_ai.capture.delivery import Rejected, deliver
from syntrace_ai.capture.speech import Finals, Soniox, Timeline, segments

ROOM = Obj(meeting="m", worker="w", started=0)
GUEST = Grant("g", "guest", "1970-01-01T00:00:01.1234567Z")


def rows(text="محتاجين login"):
    return list(segments(ROOM, GUEST, 15000, 16000, text, "mul"))


def receipt(row, status):
    return dict(participantIdentity=row["participantIdentity"], sourceSegmentId=row["sourceSegmentId"],
                status=status, sequenceNumber=1)


def test_final_only_mixed_languages_and_gap():
    timeline = Timeline()
    timeline.append(bytes(3200), 15100)
    timeline.append(bytes(3200), 17000)
    finals = Finals()
    assert not list(finals.read(dict(tokens=[dict(is_final=False, text="partial")]), timeline))
    tokens = [dict(is_final=True, text="محتاجين ", start_ms=0, end_ms=100, language="ar"),
              dict(is_final=True, text="login", start_ms=100, end_ms=200, language="en"),
              dict(is_final=True, text="<end>")]
    assert list(finals.read(dict(tokens=tokens), timeline)) == [(15000, 17000, "محتاجين login", "mul")]
    assert timeline.at(100) == 16900 and timeline.at(100, right=True) == 15100
    assert rows()[0]["consentAtUtc"] == GUEST.consent


def test_utf16_limit_stable_ids_and_batches():
    parts = rows("🚀" * 100001)
    assert len(parts) == 51 and len({x["sourceSegmentId"] for x in parts}) == 51
    assert all(len(x["text"].encode("utf-16-le")) <= 8000 for x in parts)
    assert rows() == rows() and rows("change") != rows()
    sizes = []
    async def post(method, path, *, json):
        batch = json["segments"]
        sizes.append(len(batch))
        return dict(items=[receipt(r, "accepted") for r in batch])
    asyncio.run(deliver(Obj(request=post), ROOM, parts, lambda: True))
    assert sizes == [50, 1]


@pytest.mark.parametrize("status", ["conflict", "notAuthorized", "unexpected"])
def test_permanent_receipts_never_retry(status):
    post = AsyncMock(return_value=dict(items=[receipt(rows()[0], status)]))
    with pytest.raises(Rejected):
        asyncio.run(deliver(Obj(request=post), ROOM, rows(), lambda: True))
    assert post.await_count == 1


def test_timeout_duplicate_and_withdrawal():
    post = AsyncMock(side_effect=[httpx.ReadTimeout("lab"), dict(items=[receipt(rows()[0], "duplicate")])])
    asyncio.run(deliver(Obj(request=post), ROOM, rows(), lambda: True))
    assert post.await_count == 2 and post.await_args_list[0] == post.await_args_list[1]
    post = AsyncMock(side_effect=httpx.ReadTimeout("lab"))
    with pytest.raises(Rejected):
        asyncio.run(deliver(Obj(request=post), ROOM, rows(), lambda: post.await_count == 0))
    assert post.await_count == 1


def test_withdrawal_blocks_pending_final_and_new_audio():
    async def exercise():
        allowed = True
        sent = asyncio.Event()
        class Socket:
            async def __aenter__(self):
                return self
            async def __aexit__(self, *args):
                pass
            async def send(self, frame):
                if isinstance(frame, bytes):
                    sent.set()
            async def recv(self):
                nonlocal allowed
                await sent.wait()
                allowed = False
                return json.dumps(dict(tokens=[dict(is_final=True, text="never persist", start_ms=0,
                                                   end_ms=100), dict(is_final=True, text="<end>")]))
        async def frames():
            yield Obj(frame=Obj(data=bytes(3200)))
            await asyncio.Event().wait()
        backend = Obj(request=AsyncMock())
        speech = Soniox("lab", "lab", socket=lambda *args, **kwargs: Socket())
        await asyncio.wait_for(speech(backend, ROOM, GUEST, frames(), lambda: allowed, lambda: 15100), 2)
        assert sent.is_set()
        backend.request.assert_not_called()
    asyncio.run(exercise())


def test_real_pcm_frame_through_loopback_websocket():
    rtc = pytest.importorskip("livekit.rtc")
    from websockets.asyncio.server import serve
    from websockets.asyncio.client import connect

    async def exercise():
        completed = asyncio.Event()
        async def handler(ws):
            config = json.loads(await ws.recv())
            assert config["language_hints"] == ["ar", "en"]
            assert len(await ws.recv()) == 3200
            await ws.send(json.dumps(dict(tokens=[
                dict(is_final=False, text="discard"),
                dict(is_final=True, text="محتاجين ", start_ms=0, end_ms=50, language="ar"),
                dict(is_final=True, text="login", start_ms=50, end_ms=100, language="en"),
                dict(is_final=True, text="<end>")])))
            await ws.wait_closed()

        async def frames():
            yield Obj(frame=rtc.AudioFrame(bytes(3200), 16000, 1, 1600))
            await completed.wait()

        async def post(method, path, *, json):
            row, = json["segments"]
            assert row["text"] == "محتاجين login" and row["language"] == "mul"
            assert (row["startOffsetMs"], row["endOffsetMs"]) == (15000, 15100)
            completed.set()
            return dict(items=[receipt(row, "accepted")])

        async with serve(handler, "127.0.0.1", 0) as server:
            def socket(url, **kwargs):
                return connect(f"ws://127.0.0.1:{server.sockets[0].getsockname()[1]}", **kwargs)

            speech = Soniox("lab", "lab", socket=socket)
            await asyncio.wait_for(speech(Obj(request=post), ROOM, GUEST, frames(),
                                          lambda: True, lambda: 15100), 5)
            assert completed.is_set()
    asyncio.run(exercise())
