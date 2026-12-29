"""Bounded ElevenLabs replay using SynTrace's actual capture code. No meeting endpoint."""

import argparse
import asyncio
import base64
import json
import logging
import os
import sys
import time
import wave
from contextlib import asynccontextmanager
from pathlib import Path

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parents[1] / "ai-service")]
from samples import FRAMES, WAV_HASHES, verify
from syntrace_ai.capture.cloud import ElevenLabs
from syntrace_ai.capture.evaluation import tokens
from syntrace_ai.capture.replay import replay
from syntrace_ai.capture.settings import Plan

TERMS = [
    "bug",
    "logout",
    "users",
    "fix",
    "push",
    "staging",
    "server",
    "testing",
    "release",
    "performance",
    "application",
    "optimization",
]
ENGLISH = ["general", "principles", "art", "writes", "equal", "lucidity"]
EGYPTIAN = "هيكون عنده استيعاب افضل ولكن احنا بصراحه الاربع سنين ممكن".split()
REFERENCE = "on the general principles of art mister quilter writes with equal lucidity"
ERRORS = {
    "auth_error",
    "quota_exceeded",
    "rate_limited",
    "input_error",
    "invalid_request",
    "insufficient_audio_activity",
    "transcriber_error",
    "commit_throttled",
    "session_time_limit_exceeded",
}


def score(text):
    words = " ".join(tokens(text))
    normalized = (" " + words + " ").replace(" log out ", " logout ").replace(" mr ", " mister ")
    words = set(normalized.split())
    arabic = {word.replace("ة", "ه") for word in words}
    return {
        "technicalTerms": len(words.intersection(TERMS)),
        "englishMarkers": len(words.intersection(ENGLISH)),
        "egyptianMarkers": len(arabic.intersection(EGYPTIAN)),
        "englishPhraseMatched": (" " + REFERENCE + " ") in normalized,
        "technicalHits": [int(term in words) for term in TERMS],
        "arabicPresent": any("ء" <= c <= "ي" for c in text),
    }


class Direct(connect):
    # Never forward an API key across a redirect.
    def process_redirect(self, exc):
        return exc


class Meter:
    def __init__(self, local_uri=None):
        self.local_uri = local_uri
        self.first_ms = None
        self.started = None
        self.session = False
        self.error = None

    @asynccontextmanager
    async def socket(self, url, **options):
        if not url.startswith("wss://api.elevenlabs.io/v1/speech-to-text/realtime?"):
            raise ValueError("Unapproved destination")
        if self.local_uri:
            options.pop("additional_headers")
        async with Direct(self.local_uri or url, **options) as ws:
            meter = self

            class Observed:
                async def send(self, packet):
                    if meter.started is None:
                        meter.started = time.monotonic()
                    await ws.send(packet)

                async def recv(self):
                    raw = await ws.recv()
                    data = json.loads(raw)
                    kind = data["message_type"]
                    if kind == "session_started":
                        meter.session = True
                    elif kind == "partial_transcript" and data.get("text", "").strip():
                        if meter.first_ms is None and meter.started is not None:
                            meter.first_ms = round((time.monotonic() - meter.started) * 1000)
                    elif kind in ERRORS:
                        meter.error = kind
                    return raw

            yield Observed()


async def run_sample(path, key, simulation, *, meter=None):
    received = bytearray()

    async def simulate(ws):
        await ws.send(json.dumps({"message_type": "session_started"}))
        async for raw in ws:
            data = json.loads(raw)
            received.extend(base64.b64decode(data["audio_base_64"], validate=True))
            if len(received) == 640:
                await ws.send(json.dumps({"message_type": "partial_transcript", "text": ""}))
                await ws.send(json.dumps({"message_type": "partial_transcript", "text": "lab"}))
            if data["commit"]:
                await ws.send(json.dumps({"message_type": "committed_transcript", "text": "lab"}))

    async def stream(meter):
        env = {
            "STT_PROVIDER": "elevenlabs",
            "STT_CLOUD_ALLOWLIST": "elevenlabs",
            "ELEVENLABS_API_KEY": key,
        }
        plan = Plan.parse(env, replay=True)
        provider = ElevenLabs(key, socket=meter.socket)
        async with asyncio.timeout(55):
            ok, report = await replay(path, plan, {"elevenlabs": provider})
        row = report.summary()["elevenlabs"]
        complete = (
            ok
            and meter.session
            and row["failures"] == 0
            and row["segments"] > 0
            and report.total["elevenlabs"] == FRAMES * 2
        )
        result = {
            "complete": complete,
            "sessionStarted": meter.session,
            "error": meter.error,
            "firstPartialMs": meter.first_ms,
            "finalP50Ms": row["p50Ms"],
            "finalP95Ms": row["p95Ms"],
            "seconds": row["audioSeconds"],
            "segments": row["segments"],
        }
        if complete and not simulation:
            result.update(score(" ".join(report.text["elevenlabs"])))
        return result

    if not simulation:
        return await stream(meter or Meter())
    async with serve(simulate, "127.0.0.1", 0) as server:
        port = server.sockets[0].getsockname()[1]
        result = await stream(Meter(f"ws://127.0.0.1:{port}"))
    with wave.open(str(path), "rb") as wav:
        if result["segments"] != 5:
            raise ValueError("Expected exactly five manual commits on public fixtures")
        if received != wav.readframes(FRAMES) or result["firstPartialMs"] is None:
            raise ValueError("Loopback mismatch")
    return {"complete": result["complete"], "pcmVerified": True, "seconds": result["seconds"]}


async def run(directory, live=False, *, tickets=None):
    paths = {name: directory / (name + ".wav") for name in WAV_HASHES}
    for name, path in paths.items():
        if path.is_symlink() or path.stat().st_size != 44 + FRAMES * 2:
            raise ValueError("Unexpected input")
        verify(path.read_bytes(), WAV_HASHES[name])
    key = os.environ.pop("ELEVENLABS_API_KEY", "").strip() if live else "offline"
    if live and not key:
        print("No lab credential. No audio sent.")
        return 2
    for name, path in paths.items():
        if live and tickets:
            # Mint one bounded STT credential. A rejection stops both runs before any audio.
            meter, reason = await tickets(key)
            if meter is None:
                print(
                    json.dumps(
                        {
                            "sample": name,
                            "mode": "token",
                            "complete": False,
                            "error": reason,
                            "seconds": 0,
                        }
                    )
                )
                return 1
            result = await run_sample(path, "ephemeral", simulation=False, meter=meter)
        else:
            result = await run_sample(path, key, simulation=not live)
        print(
            json.dumps(dict(sample=name, mode="live" if live else "loopback", **result)), flush=True
        )
        if not result["complete"]:
            return 1
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    parser.add_argument("--confirmed-free-live", action="store_true")
    args = parser.parse_args()
    logging.disable(logging.CRITICAL)
    try:
        sys.exit(asyncio.run(run(args.directory, args.confirmed_free_live)))
    except Exception:  # noqa: BLE001 - do not expose third-party messages in CI
        print("Lab failed. Raw provider output suppressed.", file=sys.stderr)
        sys.exit(2)
