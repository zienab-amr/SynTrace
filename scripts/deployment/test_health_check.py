"""Exercise the actual Bash release checks with local probes and no waiting."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


HEALTH = Path(__file__).with_name("health-check.sh").resolve()


class ReadinessTests(unittest.TestCase):
    def run_check(self, ready_on, *args, worker="running/0/false"):
        with tempfile.TemporaryDirectory() as tmp:
            def stub(name, body):
                path = Path(tmp, name)
                path.write_text("#!/bin/bash\n" + body)
                path.chmod(0o700)

            stub("sleep", "exit 0")
            stub("docker", """
case "$*" in
    *RestartCount*) echo "$WORKER" ;;
    *) echo running/healthy ;;
esac
""")
            stub("curl", """
case "$*" in
    *127.0.0.1:8000/health*)
        count=0
        if [[ -f "$HOME/probes" ]]; then read -r count < "$HOME/probes"; fi
        echo "$((count+1))" > "$HOME/probes"
        (( count + 1 >= READY_ON ))
        ;;
    *http_code*) echo 404 ;;
    *) exit 0 ;;
esac
""")
            result = subprocess.run(
                ["bash", str(HEALTH), *args],
                env=dict(HOME=tmp, PATH=tmp + os.pathsep + os.defpath,
                         READY_ON=str(ready_on), WORKER=worker),
                capture_output=True, text=True, timeout=15,
            )
            return result, int(Path(tmp, "probes").read_text())

    def test_slow_cold_start_still_runs_all_final_checks(self):
        result, count = self.run_check(115)
        self.assertEqual(count, 115)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Worker remained running", result.stdout)

    def test_unavailable_ai_still_blocks_release(self):
        result, count = self.run_check(141)
        self.assertEqual(count, 140)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("FAIL: AI Service Readiness", result.stdout)

    def test_existing_service_keeps_original_preflight(self):
        result, count = self.run_check(31, "--pre-deploy")
        self.assertEqual(count, 30)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("FAIL: AI Service Readiness", result.stdout)

    def test_ready_ai_does_not_override_unstable_worker(self):
        result, count = self.run_check(1, worker="running/1/false")
        self.assertEqual(count, 1)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("FAIL: Worker is not stable", result.stdout)
