"""Run with python -m syntrace_ai.capture on a single trusted worker."""
import asyncio
import os

import httpx
from livekit import rtc

from .backend import Backend
from .speech import Soniox
from .worker import Capture, supervise


async def main():
    url = os.getenv("CAPTURE_BACKEND_URL", "http://backend:8080")
    key = os.getenv("AI_API_KEY", "").strip()
    provider = os.getenv("SONIOX_API_KEY", "").strip()
    if not key or not provider or os.getenv("CAPTURE_ENABLED") != "1":
        raise SystemExit("Capture disabled or credentials missing")
    terms = [t.strip() for t in os.getenv("CAPTURE_TERMS", "").split(",") if t.strip()]
    speech = Soniox(provider, os.getenv("SONIOX_MODEL", "stt-rt-v6"), terms)
    async with httpx.AsyncClient(base_url=url, headers={"X-Internal-Api-Key": key},
                                 trust_env=False, timeout=5) as client:
        backend = Backend(client)
        await supervise(backend, lambda room: Capture(backend, room, rtc, speech),
                        limit=int(os.getenv("CAPTURE_MAX_ROOMS", "4")))


if __name__ == "__main__":
    asyncio.run(main())
