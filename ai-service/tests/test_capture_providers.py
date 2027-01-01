"""Actual protocol boundaries over loopback. No network credentials or model downloads."""

import asyncio
import base64
import json
import wave
from types import SimpleNamespace as Obj
from unittest.mock import AsyncMock
from uuid import uuid4

import httpx
import pytest

pytest.importorskip("websockets.asyncio.client")
from syntrace_ai.capture.cloud import (
    Deepgram,
    DeepgramSession,
    ElevenLabs,
    ElevenSession,
)
from syntrace_ai.capture.comparison import ComparisonBackend
from syntrace_ai.capture.delivery import Rejected
from syntrace_ai.capture.evaluation import Report, review, wer
from syntrace_ai.capture.factory import build
from syntrace_ai.capture.local import LocalWhisper
from syntrace_ai.capture.replay import replay
from syntrace_ai.capture.routing import Router, Unavailable
from syntrace_ai.capture.settings import Plan
from syntrace_ai.capture.speech import Soniox, Timeline
from syntrace_ai.capture.worker import Drain
from test_capture_speech import GUEST, ROOM, receipt
from websockets.asyncio.client import connect
from websockets.asyncio.server import serve


def run(coro):
    return asyncio.run(asyncio.wait_for(coro, timeout=6))


def test_plan_opt_in():
    assert Plan.parse({"STT_PROVIDER": "local", "STT_LOCAL_MODEL": "/model"}).providers == ("local",)
    for name in ("soniox", "deepgram", "elevenlabs"):
        key = "ELEVENLABS_API_KEY" if name == "elevenlabs" else name.upper() + "_API_KEY"
        env = {"STT_PROVIDER": name, key: "fixture"}
        with pytest.raises(ValueError):
            Plan.parse(env)
        env["STT_CLOUD_ALLOWLIST"] = name
        plan = Plan.parse(env)
        assert list(build(plan, env)) == [name]


BASE = dict(
    STT_PROVIDER="deepgram",
    STT_CLOUD_ALLOWLIST="deepgram,soniox",
    DEEPGRAM_API_KEY="fixture",
    SONIOX_API_KEY="fixture",
    STT_LOCAL_MODEL="local",
)


@pytest.mark.parametrize(
    "changes",
    [
        {"STT_MODE": "typo"},
        {"STT_PROVIDER": "unknown"},
        {"STT_PROVIDER": "local", "STT_LOCAL_MODEL": ""},
        {"STT_MODE": "fallback"},
        {"STT_FALLBACK": "local"},
        {"STT_MODE": "fallback", "STT_FALLBACK": "deepgram"},
        {"STT_MODE": "fallback", "STT_FALLBACK": "soniox", "SONIOX_API_KEY": " "},
        {"STT_MODE": "fallback", "STT_FALLBACK": "soniox", "STT_CLOUD_ALLOWLIST": "deepgram"},
        {"STT_MODE": "compare", "STT_COMPARE_PROVIDERS": "deepgram,deepgram"},
        {"STT_MODE": "compare", "STT_COMPARE_PROVIDERS": "deepgram,local"},
        {
            "STT_MODE": "compare",
            "STT_COMPARE_PROVIDERS": "deepgram,local",
            "STT_COMPARE_APPROVED": "1",
            "STT_COMPARE_MEETING_ID": str(uuid4()),
            "STT_FALLBACK": "local",
        },
        {
            "STT_MODE": "compare",
            "STT_COMPARE_PROVIDERS": "deepgram,local",
            "STT_COMPARE_APPROVED": "1",
            "STT_COMPARE_MEETING_ID": "00000000-0000-0000-0000-000000000000",
        },
        {
            "STT_MODE": "compare",
            "STT_COMPARE_PROVIDERS": "deepgram,local",
            "STT_COMPARE_MEETING_ID": str(uuid4()),
        },
        {"STT_COMPARE_PROVIDERS": "deepgram,local"},
    ],
)
def test_reject_ambiguous_or_unapproved(changes):
    with pytest.raises(ValueError):
        Plan.parse(BASE | changes)


def test_target_only_and_write_barrier():
    async def case():
        target = str(uuid4())
        env = BASE | dict(
            STT_MODE="compare",
            STT_COMPARE_MEETING_ID=target,
            STT_COMPARE_APPROVED="1",
            STT_COMPARE_PROVIDERS="local,deepgram",
        )
        assert Plan.parse(env).meeting == target

        def respond(request):
            assert request.method == "GET"
            return httpx.Response(
                200,
                json=dict(
                    page=1,
                    hasMore=False,
                    items=[
                        dict(meetingId=m, startedAtUtc="2026-01-01T00:00:00Z")
                        for m in (target, str(uuid4()))
                    ],
                ),
            )

        async with httpx.AsyncClient(
            base_url="http://test", transport=httpx.MockTransport(respond)
        ) as client:
            api = ComparisonBackend(client, target)
            assert list(await api.active()) == [target]
            for path in (
                target + "/transcript",
                target + "/capture/complete",
                str(uuid4()) + "/capture/connect",
            ):
                with pytest.raises(ValueError):
                    await api.request("POST", path)

    run(case())


def test_three_websocket_protocols_and_offline_decoder_same_pcm(tmp_path):
    async def case():
        sent = b"\x44\x22" * 4800
        wav = tmp_path / "mic.wav"
        with wave.open(str(wav), "wb") as f:
            f.setparams((1, 2, 16000, 0, "NONE", ""))
            f.writeframes(sent)
        seen = {}

        def socket(url, **kwargs):
            assert "fixture" not in url
            if "deepgram" in url:
                assert "language=multi" in url and "mip_opt_out=true" in url
                path = "/dg"
            elif "elevenlabs" in url:
                assert "scribe_v3_live" in url and "multilang_mode=true" in url
                path = "/el"
            else:
                path = "/sx"
            return connect(f"ws://127.0.0.1:{server.sockets[0].getsockname()[1]}" + path, **kwargs)

        async def handler(ws):
            path = ws.request.path
            headers = ws.request.headers
            seen[path] = bytearray()
            if path == "/sx":
                assert headers["Authorization"] == "Bearer fixture"
                assert json.loads(await ws.recv())["language_hints"] == ["ar", "en"]
            elif path == "/dg":
                assert headers["Authorization"] == "Token fixture"
            else:
                assert headers["xi-api-key"] == "fixture"
            async for data in ws:
                if isinstance(data, bytes):
                    seen[path].extend(data)
                elif path == "/dg":
                    assert json.loads(data)["type"] == "CloseStream"
                    msg = dict(
                        type="Results",
                        channel={
                            "alternatives": [
                                dict(
                                    transcript="محتاجين login",
                                    words=[
                                        dict(start=0, end=0.1, language="ar"),
                                        dict(start=0.1, end=0.3, language="en"),
                                    ],
                                )
                            ]
                        },
                    )
                    await ws.send(json.dumps(dict(msg, is_final=False)))
                    await ws.send(json.dumps(dict(msg, is_final=True)))
                    await ws.send(json.dumps(dict(type="Metadata")))
                    return
                elif path == "/el":
                    payload = json.loads(data)
                    assert payload["sample_rate"] == 16000
                    seen[path].extend(base64.b64decode(payload["audio_base_64"]))
                    if payload["commit"]:
                        for kind in ["partial_transcript", "committed_transcript"]:
                            await ws.send(json.dumps(dict(message_type=kind, text="محتاجين login")))
                        return
                else:
                    assert data == ""
                    await ws.send(
                        json.dumps(
                            dict(
                                finished=True,
                                tokens=[
                                    dict(is_final=True, start_ms=0, end_ms=300, text="محتاجين login")
                                ],
                            )
                        )
                    )
                    return

        async with serve(handler, "127.0.0.1", 0) as server:
            local = LocalWhisper.__new__(LocalWhisper)

            async def recognize(pcm, allowed):
                assert allowed()
                seen["local"] = pcm
                return "محتاجين login", "mul"

            local.recognize = recognize
            providers = dict(
                local=local,
                soniox=Soniox("fixture", "test", socket=socket),
                deepgram=Deepgram("fixture", socket),
                elevenlabs=ElevenLabs("fixture", socket),
            )
            ok, result = await replay(wav, Plan("compare", tuple(providers)), providers)
        assert ok and len(seen) == 4 and all(pcm == sent for pcm in seen.values())
        assert all(lines == ["محتاجين login"] for lines in result.text.values())
        assert all(row["segments"] == 1 for row in result.summary().values())

    run(case())


class Fake:
    def __init__(self):
        self.data = []
        self.started = asyncio.Event()

    async def run(self, packets, emit, allowed):
        self.started.set()
        async for pcm, end in packets:
            self.data.append(pcm)
            await emit(end - 10, end, "private", "en")


def event(n):
    return Obj(frame=Obj(data=bytes([n]) * 320))


def test_comparison_partial_failure_no_posts_or_transcript_logging():
    async def case():
        good = Fake()
        bad = Obj(run=AsyncMock(side_effect=Unavailable("do not print")))
        providers = {"bad": bad, "good": good}
        report = Report(providers)
        backend = Obj(request=AsyncMock())
        close = Drain()

        async def frames():
            for i in range(5):
                yield event(i)
            close.cutoff = 5000
            close.set()

        route = Router(providers, compare=True, report=report, meeting=ROOM.meeting)
        assert not await route(backend, ROOM, GUEST, frames(), lambda: True, lambda: 5000, close)
        assert len(good.data) == 5 and report.summary()["bad"]["failures"] == 1
        assert report.text is None and "private" not in json.dumps(report.summary())
        backend.request.assert_not_called()
        with pytest.raises(Rejected):
            await route(
                backend, Obj(meeting="other"), GUEST, frames(), lambda: True, lambda: 5000, close
            )

    run(case())


def test_switch_only_on_outage_no_replay_and_mark_gap_incomplete():
    async def case():
        backup = Fake()

        async def primary(packets, emit, allowed):
            assert (await anext(packets))[0] == event(1).frame.data
            await emit(4990, 5000, "first", "en")
            raise Unavailable()

        close = Drain()

        async def frames():
            yield event(1)
            await backup.started.wait()
            yield event(2)
            close.cutoff = 5000
            close.set()

        posted = []

        async def post(method, path, *, json):
            (row,) = json["segments"]
            posted.append(row["text"])
            return dict(items=[receipt(row, "accepted")])

        route = Router(dict(primary=Obj(run=primary), second=backup))
        ok = await route(Obj(request=post), ROOM, GUEST, frames(), lambda: True, lambda: 5000, close)
        assert not ok and backup.data == [event(2).frame.data] and posted == ["first", "private"]

    run(case())


@pytest.mark.parametrize("cause", ["revoked", "backend", "cancel", "drain", "expired", "cutoff"])
def test_forbidden_fallback(cause):
    async def case():
        allowed = True
        backup = Fake()
        close = Drain()

        async def frames():
            yield event(1)
            await asyncio.Event().wait()

        async def provider(packets, emit, check):
            nonlocal allowed
            await anext(packets)
            if cause == "cancel":
                raise asyncio.CancelledError()
            if cause in ("revoked", "expired"):
                allowed = False
            if cause in ("drain", "cutoff"):
                close.cutoff = 4500
                close.set()
            if cause in ("expired", "drain"):
                raise Unavailable()
            await emit(4990, 5000, "never", "en")

        backend = Obj(request=AsyncMock(side_effect=OSError("backend")))
        call = Router(dict(first=Obj(run=provider), backup=backup))(
            backend, ROOM, GUEST, frames(), lambda: allowed, lambda: 5000, close
        )
        if cause == "cancel":
            with pytest.raises(asyncio.CancelledError):
                await call
        elif cause in ("backend", "cutoff"):
            with pytest.raises(OSError if cause == "backend" else Rejected):
                await call
        else:
            assert not await call
        assert not backup.started.is_set()
        if cause != "backend":
            backend.request.assert_not_called()

    run(case())


def test_aggregate_cost_latency_quality_and_missing_labels():
    report = Report(["local", "soniox"], collect=True)
    report.audio("local", 32000)
    report.final("local", "عندنا bug", 400, 90)
    report.final("local", "log out", 800, 130)
    ref = dict(
        text="عندنا bug log out",
        terms=["bug", "logout", "release"],
        usdPerMinute={"local": 0.06},
        expected=dict(tasks=["a", "b"]),
        observed=dict(local=dict(tasks=["a", "a"])),
    )
    result = report.summary(ref)
    assert result["local"] == dict(
        audioSeconds=1,
        segments=2,
        words=4,
        failures=0,
        p50Ms=90,
        p95Ms=130,
        estimatedUsd=0.001,
        wer=0,
        arabicScriptWer=0,
        latinScriptWer=0,
        termsMatched=2,
        termsExpected=3,
        requirements=None,
        tasks=dict(precision=0.5, recall=0.5),
    )
    assert result["soniox"]["p50Ms"] is None
    assert review([], []) == dict(precision=None, recall=None) and wer("", "test") is None


def test_protocol_boundaries():
    clock = Timeline()
    clock.append(bytes(64000), 3000)
    el = ElevenSession()
    payload = json.loads(el.audio(bytes(64000), clock))
    assert payload["commit"] is True
    assert el.read(dict(message_type="committed_transcript", text="أهلا test"), clock) == (
        [(1000, 3000, "أهلا test", "mul")],
        False,
    )
    assert el.read(dict(message_type="committed_transcript_with_timestamps"), clock) == ([], False)
    assert el.end(clock) is None
    with pytest.raises(Unavailable):
        el.read(dict(message_type="quota_exceeded"), clock)
    with pytest.raises(Unavailable):
        DeepgramSession().read(dict(type="Error"), clock)


def test_offline_default_replay_denies_cloud_before_any_build(monkeypatch, tmp_path):
    import sys

    from syntrace_ai.capture import replay as entry

    monkeypatch.setenv("STT_CLOUD_ALLOWLIST", "deepgram")
    monkeypatch.setenv("DEEPGRAM_API_KEY", "fixture")
    monkeypatch.setattr(sys, "argv", ["replay", str(tmp_path / "mic.wav"), "--providers", "deepgram"])
    called = []
    monkeypatch.setattr(entry, "build", lambda *args: called.append(True))
    assert entry.main() == 2 and not called


def test_local_never_downloads_or_loads_from_a_model_name(tmp_path):
    with pytest.raises(ValueError):
        LocalWhisper(tmp_path)
    for filename in ("model.bin", "config.json"):
        (tmp_path / filename).touch()
    with pytest.raises(ValueError):
        LocalWhisper(tmp_path)


def test_local_segments_speech_flushes_tail_and_ignores_silence():
    async def case():
        decoder = LocalWhisper.__new__(LocalWhisper)
        decoder.recognize = AsyncMock(return_value=("مراجعة API", "mul"))
        emit = AsyncMock()

        async def packets():
            yield bytes(3200), 1100
            yield b"\x55\x33" * 1600, 1200
            yield bytes(22400), 1900
            yield b"\x20\x44" * 1600, 2000

        await decoder.run(packets(), emit, lambda: True)
        assert [c.args[:2] for c in emit.await_args_list] == [(1100, 1200), (1900, 2000)]

    run(case())


def test_invalid_wave_rejected_without_opening_any_socket(tmp_path):
    wav = tmp_path / "stereo.wav"
    with wave.open(str(wav), "wb") as f:
        f.setparams((2, 2, 16000, 0, "NONE", ""))
        f.writeframes(bytes(6400))
    remote = Obj(run=AsyncMock())
    with pytest.raises(ValueError):
        run(replay(wav, Plan("normal", ("soniox",)), dict(soniox=remote)))
    remote.run.assert_not_called()


def test_recover_deepgram_error_over_real_socket_without_reusing_audio():
    async def case():
        fallback = Fake()
        closing = Drain()

        async def handler(ws):
            assert await ws.recv() == event(1).frame.data
            await ws.send(json.dumps(dict(type="Error", description="private upstream details")))

        async def frames():
            yield event(1)
            await fallback.started.wait()
            yield event(2)
            closing.cutoff = 5000
            closing.set()

        async def post(method, path, *, json):
            (row,) = json["segments"]
            return dict(items=[receipt(row, "accepted")])

        async with serve(handler, "127.0.0.1", 0) as server:

            def socket(url, **kw):
                return connect(f"ws://127.0.0.1:{server.sockets[0].getsockname()[1]}", **kw)

            route = Router(dict(deepgram=Deepgram("fixture", socket), local=fallback))
            assert not await route(
                Obj(request=post), ROOM, GUEST, frames(), lambda: True, lambda: 5000, closing
            )
            assert fallback.data == [event(2).frame.data]

    run(case())


def test_slow_comparison_overflow_is_contained():
    async def case():
        async def stalled(*args):
            await asyncio.Event().wait()

        providers = dict(stalled=Obj(run=stalled), good=Fake())
        close = Drain()

        async def frames():
            for n in range(180):
                yield event(n)
                await asyncio.sleep(0)
            close.cutoff = 5000
            close.set()

        report = Report(providers)
        route = Router(providers, compare=True, report=report)
        assert not await route(None, ROOM, GUEST, frames(), lambda: True, lambda: 5000, close)
        assert report.failures["stalled"] == 1 and len(providers["good"].data) == 180

    run(case())


def test_same_track_rechecks_consent_on_both_shadows():
    async def case():
        active = True
        entered = asyncio.Event()
        stopped = []

        async def recognize(packets, emit, allowed):
            nonlocal active
            await anext(packets)
            entered.set()
            await asyncio.sleep(0)
            active = False
            assert not allowed()
            stopped.append(1)
            await emit(4990, 5000, "discard", "en")

        providers = {"a": Obj(run=recognize), "b": Obj(run=recognize)}
        report = Report(providers)
        route = Router(providers, compare=True, report=report)

        async def frames():
            yield event(1)
            await entered.wait()
            await asyncio.Event().wait()

        assert not await route(None, ROOM, GUEST, frames(), lambda: active, lambda: 5000)
        assert stopped and not report.segments

    run(case())


@pytest.mark.parametrize("acknowledged", [True, False])
def test_scribe_silent_tail_keeps_previous_commit(acknowledged):
    clock = Timeline()
    el = ElevenSession()
    final = {"message_type": "committed_transcript", "text": "done"}
    frame = bytes(64000)
    clock.append(frame, 3000)
    assert json.loads(el.audio(frame, clock))["commit"]
    if acknowledged:
        assert el.read(final, clock)[1] is False
    for ms, end in [(20, 3020), (47, 3067)]:
        tail = bytes(ms * 32)
        clock.append(tail, end)
        assert not json.loads(el.audio(tail, clock))["commit"]
    assert el.end(clock) is None
    if not acknowledged:
        assert el.read(final, clock) == ([(1000, 3000, "done", "en")], True)
    assert not el.pending


def test_scribe_faint_tail_is_not_discarded():
    clock = Timeline()
    el = ElevenSession()
    frame = bytes(64000)
    clock.append(frame, 3000)
    el.audio(frame, clock)
    el.read({"message_type": "committed_transcript", "text": "done"}, clock)
    for pcm, end in [(b"\x01\x00" + bytes(638), 3020), (bytes(1504), 3067)]:
        clock.append(pcm, end)
        el.audio(pcm, clock)
    assert json.loads(el.end(clock))["commit"]
    assert list(el.pending) == [(2000, 2067)]


@pytest.mark.parametrize("reply_kind", ["partial_transcript", "committed_transcript"])
@pytest.mark.parametrize("decision", ["grant", "revoke", "late", "cancel"])
def test_scribe_reply_during_room_close_waits_for_policy(reply_kind, decision):
    """An in-flight websocket reply can arrive before the drain policy returns."""
    from contextlib import asynccontextmanager

    async def case():
        closing = Drain()
        closing.confirm(5000)
        got_reply, exited = asyncio.Event(), asyncio.Event()
        received, writes = [], []
        valid = True
        replies = asyncio.Queue()

        class Wire:
            async def send(self, data):
                assert closing.ready.is_set() and valid
                writes.append(json.loads(data))
                if not writes[-1]["commit"]:
                    return
                closing.ready.clear()  # SFU detached the tracks, awaiting drain-policy
                replies.put_nowait(reply_kind)
                if reply_kind == "partial_transcript":
                    replies.put_nowait("committed_transcript")

            async def recv(self):
                kind = await replies.get()
                got_reply.set()
                return json.dumps({"message_type": kind, "text": "Review the release"})

        @asynccontextmanager
        async def socket(*args, **kwargs):
            try:
                yield Wire()
            finally:
                exited.set()

        async def frames():
            # A speech frame followed by silence commits before the control plane settles.
            yield Obj(frame=Obj(data=b"\x11\x22" * 16000))
            yield Obj(frame=Obj(data=bytes(32000)))
            await asyncio.Event().wait()

        async def request(method, path, json):
            assert valid and closing.is_set() and closing.ready.is_set()
            row, = json["segments"]
            assert row["endOffsetMs"] <= closing.cutoff
            received.append(row["text"])
            return {"items": [receipt(row, "accepted")]}

        times = iter((4000, 5000))
        job = asyncio.create_task(Router({"elevenlabs": ElevenLabs("fixture", socket=socket)})(
            Obj(request=request), ROOM, GUEST, frames(), lambda: valid, lambda: next(times), closing))
        await got_reply.wait()
        # Let run_socket read the pending reply, but leave the policy unresolved.
        for _ in range(16):
            await asyncio.sleep(0)
        assert not received and len(writes) == 2
        assert not exited.is_set(), "in-flight response was rejected during a temporary freeze"
        if decision == "cancel":
            job.cancel()
            with pytest.raises(asyncio.CancelledError):
                await job
        else:
            valid = decision != "revoke"
            closing.cutoff = 4999 if decision == "late" else 5000
            closing.set()
            closing.confirm(closing.cutoff)
            closing.ready.set()
            if decision == "late":
                with pytest.raises(Rejected):
                    await job
            else:
                assert await job is valid
        assert exited.is_set()
        assert received == (["Review the release"] if decision == "grant" else [])

    run(case())
