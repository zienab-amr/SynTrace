"""Construct only providers explicitly selected by the validated plan."""

from .cloud import Deepgram, ElevenLabs
from .local import LocalWhisper
from .speech import Soniox


def build(plan, env):
    def provider(name):
        if name == "local":
            return LocalWhisper(env["STT_LOCAL_MODEL"])
        if name == "deepgram":
            return Deepgram(env["DEEPGRAM_API_KEY"].strip())
        if name == "elevenlabs":
            return ElevenLabs(env["ELEVENLABS_API_KEY"].strip())
        if name == "soniox":
            terms = [t.strip() for t in env.get("CAPTURE_TERMS", "").split(",") if t.strip()]
            return Soniox(env["SONIOX_API_KEY"].strip(), env.get("SONIOX_MODEL", "stt-rt-v6"), terms)
        raise ValueError("Unsupported provider")

    return {name: provider(name) for name in plan.providers}
