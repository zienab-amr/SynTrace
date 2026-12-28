"""Exercise Compose interpolation with fixtures only. No running containers needed."""
import json
import os
from pathlib import Path
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[2]


def resolve(*, production=False, local=False, **flags):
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
    result = subprocess.check_output([*command, "config", "--format", "json"], cwd=ROOT, env=env)
    return json.loads(result)["services"]


class AiFeatureTests(unittest.TestCase):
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
