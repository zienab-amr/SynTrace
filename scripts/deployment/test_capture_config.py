import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from capture_config import enabled


class CaptureTests(unittest.TestCase):
    def setUp(self):
        self.env = dict(CAPTURE_ENABLED="1", STT_CLOUD_ALLOWLIST="soniox", CAPTURE_MAX_ROOMS="4", AI_API_KEY="test", SONIOX_API_KEY="test",
                        RABBITMQ_USER="test", RABBITMQ_PASSWORD="test")
        self.backend = dict(LiveKit__Enabled="true", AiService__EnableMeetingContract="true")
        self.services = {"ai-capture": {"environment": self.env}, "backend": {"environment": self.backend}}

    def test_off_requires_no_secrets(self):
        self.assertFalse(enabled({"ai-capture": {"environment": {"CAPTURE_ENABLED": "0"}}}))

    def test_local_only_and_cloud_consent(self):
        self.env.pop("SONIOX_API_KEY")
        self.env.update(STT_PROVIDER="local", STT_LOCAL_MODEL="/models/whisper", STT_CLOUD_ALLOWLIST="")
        self.assertTrue(enabled(self.services))
        self.env.update(STT_MODE="fallback", STT_FALLBACK="deepgram", DEEPGRAM_API_KEY="fixture")
        with self.assertRaises(ValueError):
            enabled(self.services)
        self.env.update(STT_CLOUD_ALLOWLIST="deepgram")
        self.assertTrue(enabled(self.services))

    def test_explicit_opt_in(self):
        self.assertTrue(enabled(self.services))
        for config in (self.env, self.backend):
            for name in config:
                with self.subTest(name=name):
                    old = config[name]
                    config[name] = " "
                    with self.assertRaises(ValueError):
                        enabled(self.services)
                    config[name] = old


@unittest.skipUnless(os.name == "posix", "Linux deployment shell")
class RollbackTests(unittest.TestCase):
    def test_manifest_compatibility(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / ".syntrace-deployment").mkdir()
            fake = home / "docker"
            fake.write_text('''#!/bin/sh
case "$*" in
  "image inspect "*) echo image ;;
  "compose "*"config --quiet") exit 0 ;;
  *) exit 2 ;;
esac
''')
            fake.chmod(0o700)
            script = Path(__file__).resolve().with_name("rollback.sh")
            manifest = home / "rollback.tsv"
            def check(rows, valid):
                manifest.write_text("".join(rows))
                run = subprocess.run(["bash", str(script), str(manifest)], capture_output=True, text=True,
                                     env={"HOME": tmp, "PATH": tmp + os.pathsep + os.environ["PATH"],
                                          "ROLLBACK_EXECUTE": "false"})
                self.assertEqual(run.returncode == 0, valid, run.stdout + run.stderr)
                if valid:
                    self.assertIn("Dry run completed", run.stdout)
            required = [f"{name}\timage\ttag\n" for name in (
                "backend", "worker", "ai-service", "ai-consumer", "ai-knowledge-worker",
                "react-web", "flutter-web", "gateway")]
            optional = "ai-capture\tABSENT\t-\n"
            for trace in ("ai-traceability-worker\tABSENT\t-\n", "ai-traceability-worker\timage\ttag\n"):
                check(required + [trace], True)
                check(required + [trace, optional], True)
                check(required + [trace, trace], False)
                check(required[1:] + [trace, optional], False)
