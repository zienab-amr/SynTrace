#!/usr/bin/env python3

import os
import sys
import json
import re
import fcntl
import subprocess
from pathlib import Path
from urllib.request import Request, urlopen

ROOT = Path("/home/ubuntu/projects/SynTrace")
STATE = Path.home() / ".syntrace-deployment"
CURRENT = STATE / "current-release"
BLOCKED = STATE / "deployment-blocked"

API = "https://api.github.com/repos/zienab-amr/SynTrace"
BRANCH = "sprint-6"



def api_get(path):
    request = Request(
        API + path,
        headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "SynTrace-Release-Monitor"
        }
    )

    with urlopen(request, timeout=60) as response:
        return json.load(response)

def run(*args):
    subprocess.run(args, check=True)

def output(*args):
    return subprocess.check_output(args, text=True).strip()

def operations_only(current, sha):
    # current-release always describes the images actually running on the server.
    return not output("git", "diff", "--name-only", current, sha, "--", ".",
                      ":(exclude).github/workflows/ci.yml", ":(exclude)scripts/deployment/**",
                      ":(exclude)README.md", ":(exclude)assets/*.svg")

def main():
    if BLOCKED.exists():
        print("Deployment blocked. Manual review required.")
        return

    current = CURRENT.read_text().strip()

    data = api_get(
        "/actions/workflows/ci.yml/runs"
        f"?branch={BRANCH}&event=push&per_page=1"
    )

    runs = data.get("workflow_runs", [])

    if not runs:
        print("No workflow runs found.")
        return

    release = runs[0]
    sha = release["head_sha"]

    if release["head_branch"] != BRANCH or release["event"] != "push":
        raise RuntimeError("Unexpected workflow source.")

    if release["status"] != "completed":
        print("CI is still running.")
        return

    if release["conclusion"] != "success":
        print("CI did not succeed. Deployment skipped.")
        return

    if not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise RuntimeError("Invalid release SHA.")

    if sha == current:
        print("Already running the latest release.")
        return

    jobs = api_get(
        f"/actions/runs/{release['id']}/jobs?per_page=100"
    )["jobs"]

    required = {
        "Backend and EF Validation",
        "Docker Compose Validation",
        "Release Secret Scanning"
    }

    for service in [
        "Backend", "Worker", "Migration",
        "AI", "React", "Flutter", "Capture"
    ]:
        required.add(f"Build {service}")
        required.add(f"Publish {service} to GHCR")

    passed = {
        job["name"] for job in jobs
        if job["conclusion"] == "success"
    }

    if not required.issubset(passed):
        print("CI or image publishing incomplete.")
        return

    if output("git", "branch", "--show-current") != BRANCH:
        raise RuntimeError("Unexpected Git branch.")
    if output("git", "status", "--porcelain"):
        raise RuntimeError("Working directory is not clean.")
    if output("git", "rev-parse", "HEAD") == sha and operations_only(current, sha):
        print("Tracking sprint-6. Application unchanged. Current images retained.")
        return

    print(f"Current release: {current}", flush=True)
    print(f"New release:     {sha}", flush=True)

    if "--apply" not in sys.argv:
        print("Dry run: deployment available.")
        return

    run("git", "fetch", "origin", BRANCH)

    remote = output("git", "rev-parse", "FETCH_HEAD")

    if remote != sha:
        print("Branch changed. Deployment postponed.")
        return

    run("git", "merge-base", "--is-ancestor", current, sha)
    run("git", "merge-base", "--is-ancestor", "HEAD", sha)
    if output("git", "diff", "--name-only", current, sha, "--",
              ":(icase,glob)**/migrations/**", ":(icase,glob)**/*.sql",
              "docker-compose.yml", "docker-compose.prod.yml"):
        raise RuntimeError("Database or storage changes need manual review.")
    if output("git", "diff", "--no-renames", "--name-only", "--diff-filter=D", "HEAD", sha):
        raise RuntimeError("Tracked file removals need manual review.")
    run("git", "merge", "--no-overwrite-ignore", "--ff-only", sha)
    if operations_only(current, sha):
        print("Tracking sprint-6. Application unchanged. Current images retained.")
        return

    BLOCKED.write_text(sha + "\n")
    BLOCKED.chmod(0o600)

    run("bash", "scripts/deployment/deploy.sh", sha)

    BLOCKED.unlink()

    print("Automatic deployment successful.")

if __name__ == "__main__":
    STATE.mkdir(mode=0o700, exist_ok=True)
    os.chdir(ROOT)
    os.environ["GIT_TERMINAL_PROMPT"] = "0"
    with open(STATE / "monitor.lock", "a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit(0)

        main()
