"""Pure validation shared with the deployment preflight. Never log env values."""

from dataclasses import dataclass
from uuid import UUID

CLOUD = {"soniox": "SONIOX_API_KEY", "deepgram": "DEEPGRAM_API_KEY", "elevenlabs": "ELEVENLABS_API_KEY"}
NAMES = (*CLOUD, "local")


def names(raw, options=NAMES):
    values = tuple(item.strip() for item in raw.split(",")) if raw else ()
    if len(values) != len(set(values)) or any(item not in options for item in values):
        raise ValueError("Unknown, empty or repeated provider")
    return values


@dataclass(frozen=True)
class Plan:
    mode: str
    providers: tuple
    meeting: str = ""

    @classmethod
    def parse(cls, env, *, replay=False):
        mode = env.get("STT_MODE", "normal")
        primary = env.get("STT_PROVIDER", "soniox")
        fallbacks = env.get("STT_FALLBACK", "")
        compare = env.get("STT_COMPARE_PROVIDERS", "")
        meeting = ""
        trial = env.get("STT_TRIAL_MEETING_ID", "")
        if trial and mode != "elevenlabs-trial":
            raise ValueError("Trial meeting requires the elevenlabs-trial mode")
        if mode == "elevenlabs-trial":
            if (replay or primary != "elevenlabs" or compare or fallbacks
                    or env.get("STT_CLOUD_ALLOWLIST") != "elevenlabs"
                    or env.get("STT_TRIAL_FREE_CONFIRMED") != "1"
                    or env.get("STT_COMPARE_MEETING_ID") or env.get("STT_COMPARE_APPROVED", "0") != "0"):
                raise ValueError("Trial requires one approved ElevenLabs room and verified free usage")
            meeting = str(UUID(trial))
            if not UUID(meeting).int:
                raise ValueError("A single trial meeting is required")
            providers = ("elevenlabs",)
        elif mode == "compare":
            providers = names(compare)
            if len(providers) < 2 or fallbacks:
                raise ValueError("Comparison requires different providers and no fallback")
            if not replay:
                if env.get("STT_COMPARE_APPROVED") != "1":
                    raise ValueError("Comparison requires explicit approval")
                meeting = str(UUID(env.get("STT_COMPARE_MEETING_ID", "")))
                if not UUID(meeting).int:
                    raise ValueError("A single test meeting is required")
        elif mode in ("normal", "fallback"):
            if primary not in NAMES or compare or bool(fallbacks) != (mode == "fallback"):
                raise ValueError("Inconsistent speech settings")
            providers = names(primary + ("," + fallbacks if fallbacks else ""))
        else:
            raise ValueError("Unsupported speech mode")
        allowed = names(env.get("STT_CLOUD_ALLOWLIST", ""), CLOUD)
        for name in providers:
            if name in CLOUD:
                if name not in allowed or not (env.get(CLOUD[name]) or "").strip():
                    raise ValueError("Missing cloud authorization or credential for " + name)
            elif not (env.get("STT_LOCAL_MODEL") or "").strip():
                raise ValueError("Missing local model directory")
        return cls(mode, providers, meeting)
