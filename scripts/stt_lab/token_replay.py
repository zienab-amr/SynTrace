"""Opt-in replay with one provider-issued, short-lived Scribe token per test clip."""

import argparse
import asyncio
import json
import logging
import os
import re
import sys
from contextlib import asynccontextmanager
from pathlib import Path
from urllib.parse import urlencode

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_access import reason
from probe import Meter, run
from syntrace_ai.capture.routing import Unavailable


class TokenMeter(Meter):
    def __init__(self, token):
        super().__init__()
        self.token = token

    @asynccontextmanager
    async def socket(self, url, **options):
        if not self.token:
            raise Unavailable()
        query = urlencode({"token": self.token})
        self.token = None
        options.pop("additional_headers", None)
        async with super().socket(url + "&" + query, **options) as ws:
            async with asyncio.timeout(7):
                welcome = json.loads(await ws.recv())
            if not self.session:
                self.error = reason(welcome)
                raise Unavailable()
            yield ws


def token_error(reply):
    category = reason(reply)
    if category != "permission":
        return category
    # Never echo the server's message, any part of a credential, or unknown scopes.
    value = re.sub(r"[- ]+", "_", json.dumps(reply).casefold())
    for name in ("speech_to_text_realtime", "realtime_scribe", "single_use_tokens",
                 "single_use_token", "speech_to_text", "token_generation"):
        if name in value:
            return "missing_" + name
    return category


async def issue(key, *, max_seconds=55):
    if type(max_seconds) is not int or not 1 <= max_seconds <= 55:
        raise ValueError("Invalid session budget")
    async with httpx.AsyncClient(trust_env=False, follow_redirects=False, timeout=8) as client:
        response = await client.post(
            "https://api.elevenlabs.io/v1/single-use-token/realtime_scribe",
            params={"max_session_duration_seconds": max_seconds},
            headers={"xi-api-key": key},
        )
    data = response.json()
    if response.status_code != 200:
        return None, token_error(data)
    token = data.get("token")
    if not isinstance(token, str) or not token.strip():
        return None, "empty_token"
    return TokenMeter(token), None


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path, nargs="?")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--confirmed-free-live", action="store_true")
    mode.add_argument("--scope-only", action="store_true")
    args = parser.parse_args()
    logging.disable(logging.CRITICAL)
    try:
        if args.scope_only:
            key = os.environ.pop("ELEVENLABS_API_KEY", "").strip()
            if not key:
                sys.exit("No lab credential.")
            ticket, error = asyncio.run(issue(key))
            print("Scribe token scope", "ready" if ticket else error)
            sys.exit(0 if ticket else 1)
        if args.directory is None:
            parser.error("Missing approved fixture directory")
        sys.exit(asyncio.run(run(args.directory, live=True, tickets=issue)))
    except Exception:  # noqa: BLE001 - never log a token-bearing WebSocket URL
        print("Token replay stopped. Provider response suppressed.", file=sys.stderr)
        sys.exit(2)
