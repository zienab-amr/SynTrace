"""Read the resolved Compose profile without printing secret values."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai-service"))
from syntrace_ai.capture.settings import Plan  # noqa: E402


def enabled(services):
    env = services["ai-capture"]["environment"]
    if env["CAPTURE_ENABLED"] == "0":
        return False
    if env["CAPTURE_ENABLED"] != "1":
        raise ValueError("CAPTURE_ENABLED must be 0 or 1")
    Plan.parse(env)
    for name in ("AI_API_KEY", "RABBITMQ_USER", "RABBITMQ_PASSWORD"):
        if not (env.get(name) or "").strip():
            raise ValueError("Missing capture setting " + name)
    if int(env.get("CAPTURE_MAX_ROOMS", "4")) < 1:
        raise ValueError("CAPTURE_MAX_ROOMS must be positive")
    backend = services["backend"]["environment"]
    for name in ("LiveKit__Enabled", "AiService__EnableMeetingContract"):
        if str(backend.get(name)).lower() != "true":
            raise ValueError("Capture requires " + name)
    return True


if __name__ == "__main__":
    try:
        print(int(enabled(json.load(sys.stdin)["services"])))
    except (KeyError, TypeError, ValueError):
        sys.exit("Invalid capture profile. Check LiveKit, meeting contract, speech and broker credentials.")
