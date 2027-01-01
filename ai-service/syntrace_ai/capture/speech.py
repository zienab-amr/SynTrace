"""One streaming connection per authorized microphone. Only final text leaves this module."""

import hashlib
import json
from collections import deque

from websockets.asyncio.client import connect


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
        fields = [
            room.meeting,
            grant.participant,
            grant.identity,
            grant.consent,
            start,
            end,
            language,
            index,
            part,
        ]
        source = hashlib.sha256(json.dumps(fields, ensure_ascii=False).encode()).hexdigest()
        yield dict(
            participantIdentity=grant.identity,
            sourceSegmentId=source,
            startOffsetMs=start,
            endOffsetMs=end,
            consentAtUtc=grant.consent,
            text=part,
            language=language,
        )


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
        return [
            (clock.at(tokens[0]["start_ms"]), clock.at(tokens[-1]["end_ms"], right=True), text, lang)
        ]

    def read(self, data, clock):
        if data.get("error_code") is not None:
            from .routing import Unavailable

            raise Unavailable("STT unavailable")
        for token in data.get("tokens", []):
            if token.get("is_final") is not True:
                continue
            if token["text"] in ("<end>", "<fin>"):
                yield from self.flush(clock)
                continue
            self.tokens.append(token)
            self.size += len(token["text"])
            if (
                self.size >= 3500
                or len(self.tokens) >= 500
                or token["end_ms"] - self.tokens[0]["start_ms"] >= 5000
            ):
                yield from self.flush(clock)


class Soniox:
    def __init__(self, key, model, terms=(), socket=connect):
        self.key, self.socket = key, socket
        self.config = dict(
            model=model,
            audio_format="pcm_s16le",
            sample_rate=16000,
            num_channels=1,
            language_hints=["ar", "en"],
            enable_language_identification=True,
            enable_endpoint_detection=True,
        )
        if terms:
            self.config["context"] = {"terms": list(terms)}

    def session(self):
        from .cloud import SonioxSession

        return SonioxSession(self.config)

    async def run(self, packets, emit, allowed):
        from .cloud import run_socket

        await run_socket(
            self.session(), self.socket, {"Authorization": "Bearer " + self.key}, packets, emit, allowed
        )

    async def __call__(self, *args, **kwargs):
        # Keep the original direct callable for existing integrations.
        from .routing import Router

        return await Router({"soniox": self})(*args, **kwargs)
