"""Test an approved 16 kHz mono PCM WAV through the same providers without a meeting."""

import argparse
import asyncio
import json
import os
import sys
import wave
from pathlib import Path
from types import SimpleNamespace

from .evaluation import Report
from .factory import build
from .routing import Router
from .settings import Plan
from .worker import Drain


async def replay(path, plan, providers, *, realtime=True):
    if not realtime and any(name != "local" for name in providers):
        raise ValueError("Cloud input must be paced")
    report = Report(providers, collect=True)
    closing = Drain()
    elapsed = 0
    start = asyncio.get_running_loop().time()
    loop = asyncio.get_running_loop()

    with wave.open(str(path), "rb") as wav:
        count = wav.getnframes()
        if (wav.getnchannels(), wav.getframerate(), wav.getsampwidth()) != (1, 16000, 2):
            raise ValueError("Expected mono 16 kHz signed PCM16")
        if not (0 < count <= 16000 * 300):
            raise ValueError("Expected 1 sample to 300 seconds")

        async def frames():
            nonlocal elapsed
            while pcm := wav.readframes(320):
                elapsed += len(pcm) // 2
                if realtime:
                    await asyncio.sleep(max(0, start + elapsed / 16000 - loop.time()))
                else:
                    await asyncio.sleep(0)
                yield SimpleNamespace(frame=SimpleNamespace(data=pcm))
            if count != elapsed:
                raise ValueError("Truncated WAV")
            closing.cutoff = 1000 + elapsed // 16
            closing.set()

        def offset():
            return 1000 + elapsed // 16

        # Virtual audio time is used for the frame map. Measure final receipt
        # against wall time independently, including any decoder backlog.
        class ReplayReport:
            audio = report.audio
            failure = report.failure

            @staticmethod
            def final(name, text, end, _delay):
                delay = round((loop.time() - start) * 1000) - (end - 1000)
                report.final(name, text, end, max(0, delay))

        route = Router(
            providers, compare=plan.mode == "compare", report=ReplayReport(), local_timeout=120
        )

        async def receipt(method, path, *, json):
            return dict(
                items=[
                    dict(
                        participantIdentity=row["participantIdentity"],
                        sourceSegmentId=row["sourceSegmentId"],
                        status="accepted",
                        sequenceNumber=i + 1,
                    )
                    for i, row in enumerate(json["segments"])
                ]
            )

        grant = SimpleNamespace(consent="1970-01-01T00:00:00Z", identity="demo", participant="demo")
        room = SimpleNamespace(meeting="demo", worker="demo", started=0)
        ok = await route(
            SimpleNamespace(request=receipt), room, grant, frames(), lambda: True, offset, closing
        )
    return ok, report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wav", type=Path)
    parser.add_argument("--providers", default="local", help="Comma-separated, same audio to each")
    parser.add_argument("--fallback", default="", help="Ordered alternatives for one primary")
    parser.add_argument("--allow-cloud", default="", help="Explicit list, never inherited from worker")
    parser.add_argument("--model-dir")
    parser.add_argument("--reference", type=Path)
    parser.add_argument("--show-text", action="store_true", help="Private terminal only")
    args = parser.parse_args()
    compare = "," in args.providers
    env = dict(
        os.environ,
        STT_MODE="compare" if compare else ("fallback" if args.fallback else "normal"),
        STT_PROVIDER=args.providers,
        STT_COMPARE_PROVIDERS=args.providers if compare else "",
        STT_FALLBACK=args.fallback,
        STT_CLOUD_ALLOWLIST=args.allow_cloud,
    )
    if args.model_dir:
        env["STT_LOCAL_MODEL"] = args.model_dir
    try:
        plan = Plan.parse(env, replay=True)
        reference = json.loads(args.reference.read_text(encoding="utf-8")) if args.reference else None
        if reference is not None:
            quality_check = Report(plan.providers, collect=True)
            for name in plan.providers:
                quality_check.audio(name, 32)
            quality_check.summary(reference)
        ok, result = asyncio.run(replay(args.wav, plan, build(plan, env)))
        out = dict(fullyFlushed=ok, providers=result.summary(reference))
        if args.show_text:
            out["transcripts"] = result.text
        print(json.dumps(out, ensure_ascii=False, indent=2, allow_nan=False))
        return 0 if ok else 1
    except Exception as exc:
        print(
            "Replay stopped. Check plan, model directory, permissions, WAV and reference.",
            type(exc).__name__,
            file=sys.stderr,
        )
        return 2


if __name__ == "__main__":
    sys.exit(main())
