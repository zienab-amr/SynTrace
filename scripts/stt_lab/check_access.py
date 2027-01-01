"""Read the Scribe welcome event without uploading audio. Print fixed labels only."""

import asyncio
import json
import logging
import os
import sys
from pathlib import Path

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parent))
from probe import Direct
from syntrace_ai.capture.cloud import ElevenSession


def reason(reply):
    value = json.dumps(reply).lower().replace("_", " ").replace("-", " ")
    groups = {
        "free_access_restricted": (
            "unusual activity",
            "free tier usage disabled",
            "detected unusual",
            "abuse",
            "suspicious activity",
        ),
        "ip_restricted": ("ip address", "allowlist", "whitelist", "ip not allowed"),
        "expired": ("expired", "expiry"),
        "disabled": ("disabled", "revoked"),
        "permission": (
            "missing permissions",
            "missing permission",
            "permission denied",
            "insufficient permissions",
            "does not have access",
        ),
        "invalid_key": (
            "invalid api key",
            "invalid xi api key",
            "invalid key",
            "api key is invalid",
            "api key not found",
        ),
        "missing_key": (
            "missing api key",
            "api key is required",
            "no api key",
            "must provide an api key",
        ),
        "quota": ("quota exceeded", "insufficient credits", "credit limit"),
        "tier": (
            "paid plan",
            "paid tier",
            "paid subscription",
            "upgrade your",
            "subscription required",
        ),
        "rate_limit": ("rate limited", "rate limit", "too many"),
        "auth_unspecified": ("auth error", "unauthorized", "authentication failed"),
    }
    for code, patterns in groups.items():
        if any(token in value for token in patterns):
            return code
    return "unknown"


async def check(key):
    if (
        not key
        or not key.isascii()
        or any(not 33 <= ord(c) <= 126 for c in key)
        or any(c in key for c in ("'", '"', "="))
        or key.lower().startswith("bearer")
    ):
        return {"credential": "check_format"}
    result = {}
    headers = {"xi-api-key": key}
    try:
        async with httpx.AsyncClient(trust_env=False, follow_redirects=False, timeout=8) as client:
            response = await client.get(
                "https://api.elevenlabs.io/v1/user/subscription", headers=headers
            )
            if response.status_code == 200:
                result["subscription"] = (
                    "free" if response.json().get("tier") == "free" else "not_confirmed_free"
                )
            else:
                result["subscription"] = reason(response.json())
    except (httpx.HTTPError, ValueError, AttributeError):
        result["subscription"] = "unknown"
    if result["subscription"] in {
        "invalid_key",
        "expired",
        "disabled",
        "ip_restricted",
        "free_access_restricted",
        "rate_limit",
        "not_confirmed_free",
    }:
        return result
    if not ElevenSession.url.startswith("wss://api.elevenlabs.io/v1/speech-to-text/realtime?"):
        return {"endpoint": "unexpected"}
    async with asyncio.timeout(12):
        async with Direct(
            ElevenSession.url,
            additional_headers=headers,
            proxy=None,
            open_timeout=7,
            close_timeout=1,
        ) as ws:
            message = json.loads(await ws.recv())
            result["scribe"] = (
                "ready" if message.get("message_type") == "session_started" else reason(message)
            )
    return result


if __name__ == "__main__":
    logging.disable(logging.CRITICAL)
    try:
        info = asyncio.run(check(os.environ.pop("ELEVENLABS_API_KEY", "").strip()))
    except Exception:  # noqa: BLE001 - never forward a provider response to logs
        info = {"connection": "unverified"}
    print("Scribe access check", json.dumps(info))
    sys.exit(0 if info.get("scribe") == "ready" else 1)
