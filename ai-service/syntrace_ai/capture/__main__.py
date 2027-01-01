"""Run with python -m syntrace_ai.capture on a single trusted worker."""

import asyncio
import logging
import os
import signal
import sys
import time
from pathlib import Path

import httpx

from .backend import Backend
from .comparison import ComparisonBackend, ComparisonCapture
from .factory import build
from .trial import TrialBackend
from .recovery import Journal
from .routing import Router
from .settings import Plan
from .worker import Capture, supervise

STATE = Path(os.getenv("CAPTURE_STATE", ".capture-state"))
HEALTH = STATE / "ready"


async def run_owned(channel, start):
    # One discovery process per deployment vhost. A non-robust connection
    # makes loss of the exclusive queue terminal for this process.
    await channel.declare_queue("syntrace.capture.leader", exclusive=True, durable=False, timeout=5)
    closed = channel.closed()
    if closed.done():
        raise RuntimeError("capture ownership unavailable")
    task = asyncio.create_task(start())
    try:
        await asyncio.wait((closed, task), return_when=asyncio.FIRST_COMPLETED)
        if closed.done():
            raise RuntimeError("capture ownership lost")
        await task
    finally:
        task.cancel()
        await asyncio.gather(task, return_exceptions=True)
        closed.cancel()


async def main():
    if os.getenv("CAPTURE_ENABLED") != "1" or not all(
        os.getenv(key, "").strip() for key in ("AI_API_KEY", "RABBITMQ_USER", "RABBITMQ_PASSWORD")
    ):
        raise SystemExit("Capture disabled or credentials missing")
    try:
        plan = Plan.parse(os.environ)
    except ValueError:
        raise SystemExit("Invalid speech plan, missing approval or provider settings") from None
    import aio_pika

    try:
        async with await aio_pika.connect(
            host=os.environ["RABBITMQ_HOST"],
            port=int(os.getenv("RABBITMQ_PORT", "5672")),
            login=os.environ["RABBITMQ_USER"],
            password=os.environ["RABBITMQ_PASSWORD"],
            virtualhost=os.getenv("RABBITMQ_VHOST", "/"),
            heartbeat=10,
            timeout=10,
        ) as broker:
            async with broker.channel() as channel:
                await run_owned(channel, lambda: run_capture(plan))
    except Exception as exc:
        raise SystemExit(f"Capture unavailable ({type(exc).__name__})") from None


async def run_capture(plan):
    url = os.getenv("CAPTURE_BACKEND_URL", "http://backend:8080")
    key = os.getenv("AI_API_KEY", "").strip()
    providers = await asyncio.to_thread(build, plan, os.environ)
    comparison = plan.mode == "compare"
    from livekit import rtc

    STATE.mkdir(parents=True, exist_ok=True)
    HEALTH.unlink(missing_ok=True)
    journal = None if comparison else Journal(STATE / "completion.db")
    stop = asyncio.Event()
    if sys.platform != "win32":
        for sig in (signal.SIGINT, signal.SIGTERM):
            asyncio.get_running_loop().add_signal_handler(sig, stop.set)
    async with httpx.AsyncClient(
        base_url=url, headers={"X-Internal-Api-Key": key}, trust_env=False, timeout=5
    ) as client:
        if comparison:
            backend = ComparisonBackend(client, plan.meeting)

            def factory(room):
                return ComparisonCapture(backend, room, rtc, providers)
        else:
            if plan.mode == "elevenlabs-trial":
                backend = TrialBackend(client, plan.meeting)
            else:
                backend = Backend(client)
            speech = Router(providers)

            def factory(room):
                return Capture(backend, room, rtc, speech)

        try:
            if plan.mode == "elevenlabs-trial":
                backend.check_journal(journal)
            await supervise(
                backend,
                factory,
                limit=int(os.getenv("CAPTURE_MAX_ROOMS", "4")),
                journal=journal,
                stop=stop,
                heartbeat=HEALTH.touch,
            )
        finally:
            HEALTH.unlink(missing_ok=True)
            if journal is not None:
                journal.db.close()


if __name__ == "__main__":
    if sys.argv[1:] == ["--health"]:
        sys.exit(0 if HEALTH.exists() and 0 <= time.time() - HEALTH.stat().st_mtime < 30 else 1)
    logging.basicConfig(level=logging.WARNING)
    logger = logging.getLogger("syntrace_ai.capture")
    logger.propagate = False
    logger.setLevel(logging.INFO)
    handler = logging.StreamHandler()
    handler.setFormatter(
        logging.Formatter('{"component":"capture","level":"%(levelname)s","event":"%(message)s"}')
    )
    logger.addHandler(handler)
    asyncio.run(main())
