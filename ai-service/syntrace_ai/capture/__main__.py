"""Run with python -m syntrace_ai.capture on a single trusted worker."""
import asyncio
import logging
import os
from pathlib import Path
import signal
import sys
import time

import httpx

from .backend import Backend
from .speech import Soniox
from .worker import Capture, supervise
from .recovery import Journal

STATE = Path(os.getenv("CAPTURE_STATE", ".capture-state"))
HEALTH = STATE / "ready"


async def main():
    url = os.getenv("CAPTURE_BACKEND_URL", "http://backend:8080")
    key = os.getenv("AI_API_KEY", "").strip()
    provider = os.getenv("SONIOX_API_KEY", "").strip()
    if not key or not provider or os.getenv("CAPTURE_ENABLED") != "1":
        raise SystemExit("Capture disabled or credentials missing")
    from livekit import rtc
    STATE.mkdir(parents=True, exist_ok=True)
    HEALTH.unlink(missing_ok=True)
    journal = Journal(STATE / "completion.db")
    stop = asyncio.Event()
    if sys.platform != "win32":
        for sig in (signal.SIGINT, signal.SIGTERM):
            asyncio.get_running_loop().add_signal_handler(sig, stop.set)
    terms = [t.strip() for t in os.getenv("CAPTURE_TERMS", "").split(",") if t.strip()]
    speech = Soniox(provider, os.getenv("SONIOX_MODEL", "stt-rt-v6"), terms)
    async with httpx.AsyncClient(base_url=url, headers={"X-Internal-Api-Key": key},
                                 trust_env=False, timeout=5) as client:
        backend = Backend(client)
        try:
            await supervise(backend, lambda room: Capture(backend, room, rtc, speech),
                            limit=int(os.getenv("CAPTURE_MAX_ROOMS", "4")),
                            journal=journal, stop=stop, heartbeat=HEALTH.touch)
        finally:
            HEALTH.unlink(missing_ok=True)
            journal.db.close()


if __name__ == "__main__":
    if sys.argv[1:] == ["--health"]:
        sys.exit(0 if HEALTH.exists() and 0 <= time.time() - HEALTH.stat().st_mtime < 30 else 1)
    logging.basicConfig(level=logging.WARNING)
    logger = logging.getLogger("syntrace_ai.capture")
    logger.propagate = False
    logger.setLevel(logging.INFO)
    handler = logging.StreamHandler()
    handler.setFormatter(logging.Formatter('{"component":"capture","level":"%(levelname)s","event":"%(message)s"}'))
    logger.addHandler(handler)
    asyncio.run(main())
