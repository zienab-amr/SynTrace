"""One streaming connection per authorized microphone. Only final text leaves this module."""
import asyncio
import hashlib
import json
from collections import deque

from websockets.asyncio.client import connect

from .backend import instant
from .delivery import Rejected, deliver


def split_text(text):
    # .NET checks UTF-16 code units. Avoid splitting a surrogate pair.
    start = size = 0
    for i, char in enumerate(text):
        units = 2 if ord(char) > 65535 else 1
        if size + units > 4000:
            if text[start:i].strip():
                yield text[start:i].strip()
            start, size = i, 0
        size += units
    if text[start:].strip():
        yield text[start:].strip()


def segments(room, grant, start, end, text, language):
    if start < 0 or end < start or end > 604800000:
        raise ValueError("invalid meeting range")
    for index, part in enumerate(split_text(text)):
        fields = [room.meeting, grant.participant, grant.identity, grant.consent,
                  start, end, language, index, part]
        source = hashlib.sha256(json.dumps(fields, ensure_ascii=False).encode()).hexdigest()
        yield dict(participantIdentity=grant.identity, sourceSegmentId=source,
                   startOffsetMs=start, endOffsetMs=end, consentAtUtc=grant.consent,
                   text=part, language=language)


class Timeline:
    """Map provider PCM time to backend meeting time, including pauses in reception."""
    def __init__(self):
        self.frames = deque(maxlen=6000)
        self.samples = 0

    def append(self, pcm, end):
        if not pcm or len(pcm) % 2:
            raise ValueError("invalid PCM")
        begin = self.samples / 16
        self.samples += len(pcm) // 2
        stop = self.samples / 16
        self.frames.append((begin, stop, end - (stop - begin)))

    def at(self, ms, *, right=False):
        if type(ms) is not int or ms < 0:
            raise ValueError("invalid token timestamp")
        for start, stop, offset in reversed(self.frames):
            if start <= ms <= stop and (not right or ms > start or ms == 0):
                return int(offset + ms - start)
        raise ValueError("timestamp outside audio buffer")


class Finals:
    def __init__(self):
        self.tokens = []
        self.size = 0

    def flush(self, clock):
        tokens, self.tokens = self.tokens, []
        self.size = 0
        text = "".join(t["text"] for t in tokens).strip()
        if not text:
            return []
        languages = {t.get("language") for t in tokens if t.get("language")}
        lang = next(iter(languages)) if len(languages) == 1 else "mul" if languages else None
        return [(clock.at(tokens[0]["start_ms"]), clock.at(tokens[-1]["end_ms"], right=True), text, lang)]

    def read(self, data, clock):
        if data.get("error_code") is not None:
            raise Rejected("STT unavailable")
        for token in data.get("tokens", []):
            if token.get("is_final") is not True:
                continue
            if token["text"] in ("<end>", "<fin>"):
                yield from self.flush(clock)
                continue
            self.tokens.append(token)
            self.size += len(token["text"])
            if self.size >= 3500 or len(self.tokens) >= 500 or token["end_ms"] - self.tokens[0]["start_ms"] >= 5000:
                yield from self.flush(clock)


class Soniox:
    def __init__(self, key, model, terms=(), socket=connect):
        self.key, self.socket = key, socket
        self.config = dict(model=model, audio_format="pcm_s16le", sample_rate=16000, num_channels=1,
                           language_hints=["ar", "en"], enable_language_identification=True,
                           enable_endpoint_detection=True)
        if terms:
            self.config["context"] = {"terms": list(terms)}

    async def __call__(self, backend, room, grant, stream, authorized, offset, closing=None):
        if not authorized():
            return
        clock, finals = Timeline(), Finals()
        consent = (instant(grant.consent) - room.started) * 1000
        audio = asyncio.Queue(maxsize=100)
        if closing is None:
            from .worker import Drain
            closing = Drain()
        ended = asyncio.Event()

        async def capture():
            async for event in stream:
                await closing.ready.wait()
                if closing.is_set() or not authorized():
                    return
                pcm = bytes(event.frame.data)
                end = offset()
                if end - len(pcm) / 32 >= consent + 1:
                    await asyncio.wait_for(audio.put((pcm, end)), 0.4)

        async def send(ws):
            while True:
                packet = await audio.get()
                await closing.ready.wait()
                if not authorized():
                    return
                if packet is None:
                    ended.set()
                    await ws.send("")  # Soniox EOS is a text frame, not zero-length PCM
                    return
                pcm, end = packet
                if closing.is_set() and end > closing.cutoff:
                    raise Rejected("audio after stop")
                clock.append(pcm, end)
                async with asyncio.timeout(2):
                    await ws.send(pcm)

        async def receive(ws):
            while authorized():
                finished = False
                try:
                    message = await asyncio.wait_for(ws.recv(), 0.8 if finals.tokens else 20)
                except TimeoutError:
                    if not finals.tokens:
                        raise
                    chunks = finals.flush(clock)
                else:
                    data = json.loads(message)
                    chunks = list(finals.read(data, clock))
                    if data.get("finished") is True:
                        finished = True
                        chunks.extend(finals.flush(clock))
                for start, end, text, lang in chunks:
                    if not authorized():
                        return
                    if start < consent:
                        raise Rejected("before consent")
                    rows = list(segments(room, grant, start, end, text, lang))
                    await deliver(backend, room, rows, authorized)
                if finished:
                    return ended.is_set()
            return False

        tasks = [asyncio.create_task(capture())]
        try:
            async with self.socket("wss://stt-rt.soniox.com/transcribe-websocket",
                                   additional_headers={"Authorization": "Bearer " + self.key},
                                   open_timeout=5, close_timeout=1, max_queue=16, proxy=None) as ws:
                if not authorized():
                    return
                await ws.send(json.dumps(self.config))
                sender = asyncio.create_task(send(ws))
                receiver = asyncio.create_task(receive(ws))
                finish = asyncio.create_task(closing.wait())
                tasks.extend([sender, receiver, finish])
                try:
                    done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                    for task in done:
                        task.result()
                    if not closing.is_set() or not authorized():
                        return False
                    tasks[0].cancel()
                    await asyncio.gather(tasks[0], return_exceptions=True)
                    async with asyncio.timeout(12):
                        await audio.put(None)
                        await sender
                        return await receiver
                finally:
                    for task in tasks:
                        task.cancel()
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
