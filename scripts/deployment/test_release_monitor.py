"""Exercise the release gates with no network or running stack."""
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location("monitor", Path(__file__).with_name("release-monitor.py"))
monitor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(monitor)


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.sha = "a" * 40
        self.release = dict(head_sha=self.sha, head_branch="sprint-6", event="push",
                            id=123, status="completed", conclusion="success")
        names = ["Backend and EF Validation", "Docker Compose Validation", "Release Secret Scanning"]
        for service in ("Backend", "Worker", "Migration", "AI", "React", "Flutter", "Capture"):
            names.extend(["Build " + service, "Publish " + service + " to GHCR"])
        self.jobs = [dict(name=name, conclusion="success") for name in names]
        self.run_cmd = Mock()
        self.block = Mock()
        self.block.exists.return_value = False
        self.removed = ""
        self.runtime = ""
        self.schema = ""
        self.remote = self.sha

    def output(self, *args):
        if args[1] == "branch":
            return "sprint-6"
        if args[1] == "rev-parse":
            return self.remote if args[-1] == "FETCH_HEAD" else "b" * 40
        if args[1] == "diff":
            if "--diff-filter=D" in args:
                return self.removed
            if "docker-compose.yml" in args:
                return self.schema
            return self.runtime
        return ""

    def check(self):
        api = Mock(side_effect=[{"workflow_runs": [self.release]}, {"jobs": self.jobs}])
        current = Mock()
        current.read_text.return_value = "b" * 40
        with patch.multiple(monitor, CURRENT=current, BLOCKED=self.block, api_get=api,
                            run=self.run_cmd, output=self.output), patch("sys.argv", ["monitor", "--apply"]):
            monitor.main()
        self.assertIn("branch=sprint-6&event=push", api.call_args_list[0].args[0])

    def test_operations_only_fast_forward(self):
        self.check()
        self.run_cmd.assert_called_with("git", "merge", "--no-overwrite-ignore", "--ff-only", self.sha)
        self.block.write_text.assert_not_called()

    def test_app_deploy(self):
        self.runtime = "backend/file.cs"
        self.check()
        self.run_cmd.assert_called_with("bash", "scripts/deployment/deploy.sh", self.sha)

    def test_wrong_branch(self):
        self.release["head_branch"] = "sprint-5"
        with self.assertRaises(RuntimeError):
            self.check()
        self.run_cmd.assert_not_called()

    def test_missing_image(self):
        self.jobs.pop()
        self.check()
        self.run_cmd.assert_not_called()

    def test_changed_head(self):
        self.remote = "c" * 40
        self.check()
        self.run_cmd.assert_called_once_with("git", "fetch", "origin", "sprint-6")

    def test_schema_review(self):
        self.schema = "backend/Migrations/A.cs"
        with self.assertRaisesRegex(RuntimeError, "storage"):
            self.check()
        self.block.write_text.assert_not_called()

    def test_removal_review(self):
        self.removed = "old.txt"
        with self.assertRaisesRegex(RuntimeError, "removals"):
            self.check()
        self.block.write_text.assert_not_called()
