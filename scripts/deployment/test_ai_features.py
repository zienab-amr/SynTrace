"""Exercise Compose interpolation with fixtures only. No running containers needed."""
import json
import os
from pathlib import Path
import subprocess
import unittest

from capture_config import enabled


ROOT = Path(__file__).resolve().parents[2]


def resolve(*, production=False, local=False, meeting_lab=False, trial=False, **flags):
    env = {
        "PATH": os.environ["PATH"],
        "RELEASE_TAG": "test",
        "JWT_KEY": "fixture",
        "RABBITMQ_USER": "fixture",
        "RABBITMQ_PASSWORD": "fixture",
        "MSSQL_SA_PASSWORD": "fixture",
        "NEO4J_PASSWORD": "fixture",
        "AI_API_KEY": "fixture",
        "SYNTRACE_SMTP_EMAIL": "local@example.invalid",
        "SYNTRACE_SMTP_APP_PASSWORD": "fixture",
        "SYNTRACE_GITHUB_PRIVATE_KEY_FILE": "/tmp/fixture.pem",
        **flags,
    }
    command = ["docker", "compose", "--env-file", os.devnull, "--profile", "ai",
               "--profile", "web", "--profile", "capture", "-f", "docker-compose.yml"]
    if production:
        command.extend(["-f", "docker-compose.prod.yml"])
    if local:
        command.extend(["-f", "docker-compose.whisper.yml"])
    if meeting_lab:
        command.extend(["-f", "docker-compose.meeting-lab.yml"])
    if trial:
        command.extend(["-f", "scripts/meeting_lab/elevenlabs-trial.yml"])
    result = subprocess.check_output([*command, "config", "--format", "json"], cwd=ROOT, env=env)
    return json.loads(result)["services"]


class AiFeatureTests(unittest.TestCase):
    def test_meeting_lab_matches_isolated_analysis(self):
        settings = subprocess.check_output(
            ["bash", "-c", "source scripts/meeting_lab/analysis-env.sh && env"],
            cwd=ROOT, env={"PATH": os.environ["PATH"], "LAB_INTERNAL": "fixture"}, text=True)
        lab = dict(line.split("=", 1) for line in settings.splitlines() if "=" in line)
        services = resolve(meeting_lab=True, EMBED_MODEL=lab["EMBED_MODEL"],
                           GROQ_API_KEY="fixture", OPENROUTER_API_KEY="fixture",
                           SYNTRACE_ENABLE_MEETING_PUBLICATION_DISPATCH="true",
                           SYNTRACE_ENABLE_JIRA_WRITE_DISPATCH="true")
        api = services["backend"]["environment"]
        self.assertEqual(api["AiService__TimeoutSeconds"], "160")
        self.assertEqual(api["MeetingPublication__EnableJiraDispatch"], "false")
        self.assertEqual(api["JiraWriteDispatch__EnableDispatch"], "false")
        ai = services["ai-service"]
        for key, value in lab.items():
            if key.startswith("MEETING_") or key in ("OLLAMA_CHAT_MODEL", "EMBED_MODEL"):
                self.assertEqual(ai["environment"][key], value, key)
        for key in ("GROQ_API_KEY", "OPENROUTER_API_KEY", "GROQ_FALLBACK_API_KEY", "OPENROUTER_FALLBACK_API_KEY"):
            self.assertFalse(ai["environment"].get(key))
        for service, key in (("ollama-pull", "EMBED_MODEL"), ("ollama-pull-chat", "OLLAMA_CHAT_MODEL")):
            self.assertEqual(services[service]["command"], ["pull", lab[key]])
            self.assertEqual(ai["depends_on"][service]["condition"], "service_completed_successfully")
        self.assertIn("ai-setup", ai["depends_on"])
        self.assertNotIn("ollama-pull-chat", resolve(production=True))

    def test_meeting_lab_requires_separate_capture_opt_in_and_allowlist(self):
        flags = dict(CAPTURE_ENABLED="1", LIVEKIT_ENABLED="true", CAPTURE_RABBITMQ_USER="fixture",
                     CAPTURE_RABBITMQ_PASSWORD="fixture", ELEVENLABS_API_KEY="fixture",
                     SONIOX_API_KEY="fixture", DEEPGRAM_API_KEY="fixture", STT_PROVIDER="soniox",
                     STT_MODE="fallback", STT_FALLBACK="deepgram")
        self.assertFalse(enabled(resolve(meeting_lab=True, **flags)))
        flags["MEETING_LAB_CAPTURE_ENABLED"] = "1"
        with self.assertRaises(ValueError):
            enabled(resolve(meeting_lab=True, **flags))
        services = resolve(meeting_lab=True, STT_CLOUD_ALLOWLIST="elevenlabs", **flags)
        self.assertTrue(enabled(services))
        env = services["ai-capture"]["environment"]
        self.assertEqual((env["STT_MODE"], env["STT_PROVIDER"]), ("normal", "elevenlabs"))
        self.assertFalse(env["SONIOX_API_KEY"] or env["DEEPGRAM_API_KEY"] or env["STT_FALLBACK"])
        for name, service in services.items():
            if name != "ai-capture":
                self.assertNotIn("ELEVENLABS_API_KEY", service.get("environment", {}))

    def test_capture_isolated_credentials_and_local_overlay(self):
        for production in (False, True):
            services = resolve(production=production, STT_MODE="compare",
                               STT_COMPARE_PROVIDERS="deepgram,elevenlabs",
                               DEEPGRAM_API_KEY="fixture", ELEVENLABS_API_KEY="fixture")
            for name, service in services.items():
                env = service.get("environment", {})
                if name != "ai-capture":
                    self.assertFalse({"DEEPGRAM_API_KEY", "ELEVENLABS_API_KEY"} & env.keys())
                    continue
                self.assertEqual(env["STT_CLOUD_ALLOWLIST"], "")
                self.assertEqual(env["STT_COMPARE_APPROVED"], "0")
                self.assertEqual(env["STT_COMPARE_PROVIDERS"], "deepgram,elevenlabs")
        capture = resolve(local=True, STT_LOCAL_MODEL="/tmp/whisper-test")["ai-capture"]
        self.assertEqual(capture["environment"]["STT_PROVIDER"], "local")
        self.assertEqual(capture["build"]["args"]["WITH_WHISPER"], "1")
        mount, = [v for v in capture["volumes"] if v["target"] == "/models/whisper"]
        self.assertTrue(mount["read_only"])
        self.assertEqual(mount["source"], "/tmp/whisper-test")
        self.assertEqual(capture["environment"]["CAPTURE_ENABLED"], "0")

    def test_elevenlabs_trial_requires_its_own_opt_in_and_only_one_provider(self):
        meeting = "414dcd4e-f511-4a3f-be39-0970121ac7eb"
        flags = dict(trial=True, CAPTURE_ENABLED="1", STT_TRIAL_MEETING_ID=meeting,
                     LIVEKIT_ENABLED="true", SYNTRACE_ENABLE_MEETING_CONTRACT="true",
                     CAPTURE_RABBITMQ_USER="fixture", CAPTURE_RABBITMQ_PASSWORD="fixture",
                     SONIOX_API_KEY="fixture", DEEPGRAM_API_KEY="fixture", ELEVENLABS_API_KEY="fixture",
                     STT_MODE="fallback", STT_PROVIDER="soniox", STT_FALLBACK="deepgram")
        self.assertFalse(enabled(resolve(**flags)))
        flags["MEETING_TRIAL_CAPTURE_ENABLED"] = "1"
        with self.assertRaises(ValueError):
            enabled(resolve(STT_CLOUD_ALLOWLIST="elevenlabs", **flags))
        flags["STT_TRIAL_FREE_CONFIRMED"] = "1"
        with self.assertRaises(ValueError):
            enabled(resolve(**flags))
        services = resolve(STT_CLOUD_ALLOWLIST="elevenlabs", **flags)
        self.assertTrue(enabled(services))
        env = services["ai-capture"]["environment"]
        self.assertEqual((env["STT_MODE"], env["STT_TRIAL_MEETING_ID"]), ("elevenlabs-trial", meeting))
        self.assertEqual((env["STT_PROVIDER"], env["CAPTURE_MAX_ROOMS"]), ("elevenlabs", "1"))
        self.assertEqual(env["ELEVENLABS_API_KEY"], "fixture")
        for key in ("STT_FALLBACK", "SONIOX_API_KEY", "DEEPGRAM_API_KEY"):
            self.assertFalse(env[key])

    def test_paired_api_and_web_defaults(self):
        for production in (False, True):
            with self.subTest(production=production):
                services = resolve(production=production)
                api = services["backend"]["environment"]
                self.assertEqual(api["AiService__EnableAssistantStreaming"], "true")
                self.assertEqual(api["AiService__EnableMeetingContract"], "true")
                if not production:
                    args = services["flutter-web"]["build"]["args"]
                    self.assertEqual(args["ENABLE_MEETING_CONTRACT"], "true")
                self.assertEqual(api["MeetingPublication__EnableJiraDispatch"], "false")
                self.assertEqual(api["JiraWriteDispatch__EnableDispatch"], "false")
                self.assertEqual(services["ai-capture"]["environment"]["CAPTURE_ENABLED"], "0")

    def test_streaming_and_meetings_can_be_disabled_independently(self):
        for streaming, meetings in (("false", "true"), ("true", "false")):
            with self.subTest(streaming=streaming, meetings=meetings):
                services = resolve(SYNTRACE_ENABLE_ASSISTANT_STREAMING=streaming,
                                   SYNTRACE_ENABLE_MEETING_CONTRACT=meetings)
                api = services["backend"]["environment"]
                self.assertEqual(api["AiService__EnableAssistantStreaming"], streaming)
                self.assertEqual(api["AiService__EnableMeetingContract"], meetings)
                args = services["flutter-web"]["build"]["args"]
                self.assertEqual(args["ENABLE_MEETING_CONTRACT"], meetings)
