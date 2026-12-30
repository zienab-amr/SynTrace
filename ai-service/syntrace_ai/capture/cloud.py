"""Streaming protocols. Only finalized speech reaches the shared delivery path."""

import asyncio
import base64
import json
import re
from collections import deque

from websockets.asyncio.client import connect
from websockets.exceptions import WebSocketException

from .delivery import Rejected
from .routing import StreamAuthorization, Unavailable
from .speech import Finals, Timeline


def language(text, hints=()):
    codes = {v.lower().split("-")[0] for v in hints if isinstance(v, str) and v}
    if re.search("[ء-ي]", text) and re.search("[a-zA-Z]", text):
        return "mul"
    if len(codes) == 1:
        return next(iter(codes))
    if codes:
        return "mul"
    if re.search("[ء-ي]", text):
        return "ar"
    return "en" if re.search("[a-zA-Z]", text) else None


class SonioxSession:
    url = "wss://stt-rt.soniox.com/transcribe-websocket"
    keepalive = '{"type":"keepalive"}'

    def __init__(self, config):
        self.config = json.dumps(config)
        self.finals = Finals()

    def audio(self, pcm, clock):
        return pcm

    def end(self, clock):
        return ""

    def read(self, data, clock):
        chunks = list(self.finals.read(data, clock))
        done = data.get("finished") is True
        if done:
            chunks.extend(self.finals.flush(clock))
        return chunks, done


class DeepgramSession:
    url = (
        "wss://api.deepgram.com/v1/listen?model=nova-3&language=multi"
        "&language_hint=ar&language_hint=en&encoding=linear16&sample_rate=16000"
        "&channels=1&interim_results=false&punctuate=true&mip_opt_out=true"
    )
    config = None
    keepalive = '{"type":"KeepAlive"}'
    finals = None

    def audio(self, pcm, clock):
        return pcm

    def end(self, clock):
        return '{"type":"CloseStream"}'

    def read(self, data, clock):
        kind = data["type"]
        if kind == "Error" or "err_code" in data:
            raise Unavailable()
        if kind == "Metadata":
            return [], True
        if kind != "Results" or data.get("is_final") is not True:
            return [], False
        alt = data["channel"]["alternatives"][0]
        text = alt["transcript"].strip()
        if not text:
            return [], False
        words = alt.get("words") or []
        if words:
            start, end = words[0]["start"], words[-1]["end"]
        else:
            start, end = data["start"], data["start"] + data["duration"]
        codes = alt.get("languages") or [w.get("language") for w in words]
        return [
            (
                clock.at(round(start * 1000)),
                clock.at(round(end * 1000), right=True),
                text,
                language(text, codes),
            )
        ], False


class ElevenSession:
    # Manual commits provide exact request boundaries without double-counting the
    # separate, delayed timestamp event. All mutable state is per microphone.
    url = (
        "wss://api.elevenlabs.io/v1/speech-to-text/realtime?model_id=scribe_v3_live"
        "&audio_format=pcm_16000&multilang_mode=true&commit_strategy=manual&keepalive_interval_ms=4000"
    )
    config = None
    finals = None
    keepalive = None

    def __init__(self):
        self.pending = deque()
        self.begin = 0
        self.silence = 0
        self.has_signal = False
        self.ending = False

    def chunk(self, pcm, clock, commit):
        if commit:
            if len(self.pending) >= 4:
                raise Unavailable("Unacknowledged commits")
            stop = clock.samples // 16
            self.pending.append((self.begin, stop))
            self.begin = stop
            self.silence = 0
            self.has_signal = False
        return json.dumps(
            dict(
                message_type="input_audio_chunk",
                sample_rate=16000,
                audio_base_64=base64.b64encode(pcm).decode("ascii"),
                commit=commit,
            )
        )

    def audio(self, pcm, clock):
        duration = clock.samples // 16 - self.begin
        peak = max(map(abs, memoryview(pcm).cast("h")))
        self.has_signal = self.has_signal or peak != 0
        quiet = peak < 328
        self.silence = self.silence + len(pcm) if quiet else 0
        return self.chunk(pcm, clock, duration >= 20000 or (duration >= 2000 and self.silence >= 22400))

    def end(self, clock):
        self.ending = True
        # A trailing zero-filled packet after a commit needs no second commit.
        # Still drain previous replies and flush even sub-threshold nonzero audio.
        if self.begin and not self.has_signal:
            return None
        if clock.samples // 16 > self.begin:
            return self.chunk(b"", clock, True)
        return None

    def read(self, data, clock):
        kind = data["message_type"]
        if kind in {"session_started", "partial_transcript", "committed_transcript_with_timestamps"}:
            return [], False
        if kind != "committed_transcript" or not self.pending:
            raise Unavailable()
        start, end = self.pending.popleft()
        text = data["text"].strip()
        chunks = []
        if text:
            chunks.append((clock.at(start), clock.at(end, right=True), text, language(text)))
        return chunks, self.ending and not self.pending


class Deepgram:
    def __init__(self, key, socket=connect):
        self.key, self.socket = key, socket

    async def run(self, packets, emit, allowed):
        await run_socket(
            DeepgramSession(),
            self.socket,
            {"Authorization": "Token " + self.key},
            packets,
            emit,
            allowed,
        )


class ElevenLabs:
    def __init__(self, key, socket=connect):
        self.key, self.socket = key, socket

    async def run(self, packets, emit, allowed):
        await run_socket(ElevenSession(), self.socket, {"xi-api-key": self.key}, packets, emit, allowed)


async def run_socket(protocol, socket, headers, packets, emit, allowed):
    # Scope conversion to the transport only. Never fail over on backend HTTP
    # errors, consent rejection, timeline violations or task cancellation.
    clock = Timeline()
    ended = False
    last_audio = asyncio.get_running_loop().time()
    delivered = asyncio.Event()
    delivered.set()

    async def write(ws, data):
        if not allowed():
            raise Rejected("Permission expired")
        try:
            async with asyncio.timeout(2):
                await ws.send(data)
        except (OSError, WebSocketException):
            raise Unavailable() from None

    async def send(ws):
        nonlocal ended, last_audio
        async for pcm, end in packets:
            last_audio = asyncio.get_running_loop().time()
            clock.append(pcm, end)
            await write(ws, protocol.audio(pcm, clock))
        ended = True
        message = protocol.end(clock)
        if message is not None:
            await write(ws, message)
        elif not protocol.pending:
            await delivered.wait()
            return True
        return False

    async def receive(ws):
        while True:
            pending = protocol.finals and protocol.finals.tokens
            try:
                raw = await asyncio.wait_for(ws.recv(), 0.8 if pending else 30)
            except TimeoutError:
                if not pending:
                    # A quiet microphone need not produce provider messages.
                    # WebSocket pings detect transport failures during idle time.
                    if asyncio.get_running_loop().time() - last_audio >= 25 and not ended:
                        continue
                    raise Unavailable() from None
                chunks, done = protocol.finals.flush(clock), False
            except (WebSocketException, OSError):
                raise Unavailable() from None
            else:
                # The socket can return a partial or final after LiveKit detaches
                # the tracks but before the backend supplies the final grants.
                # Hold this reply only. Do not parse, post or send more audio here.
                if isinstance(allowed, StreamAuthorization):
                    await allowed.wait_ready()
                if not allowed():
                    raise Rejected("Permission expired")
                try:
                    chunks, done = protocol.read(json.loads(raw), clock)
                except (IndexError, KeyError, TypeError, AttributeError, ValueError, OverflowError):
                    raise Unavailable("Invalid provider response") from None
            delivered.clear()
            for chunk in chunks:
                await emit(*chunk)
            delivered.set()
            if done:
                if not ended:
                    raise Unavailable("Unexpected close")
                return

    async def keepalive(ws):
        while True:
            await asyncio.sleep(4)
            if not ended and allowed() and asyncio.get_running_loop().time() - last_audio >= 3:
                await write(ws, protocol.keepalive)

    client = socket(
        protocol.url,
        additional_headers=headers,
        open_timeout=5,
        close_timeout=1,
        max_queue=16,
        proxy=None,
    )
    try:
        ws = await client.__aenter__()
    except (WebSocketException, OSError):
        raise Unavailable() from None
    tasks = []
    try:
        if protocol.config:
            await write(ws, protocol.config)
        sender = asyncio.create_task(send(ws))
        receiver = asyncio.create_task(receive(ws))
        tasks = [sender, receiver]
        if protocol.keepalive:
            tasks.append(asyncio.create_task(keepalive(ws)))
        done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        for task in done:
            task.result()
        if sender in done and sender.result():
            return
        await receiver
        await sender
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        await client.__aexit__(None, None, None)
