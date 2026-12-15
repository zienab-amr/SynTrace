#!/usr/bin/env python3
"""Fail closed on credential files in the exported release filesystem."""
import re
import sys
import tarfile
from pathlib import PurePosixPath

private_key = re.compile(rb"(?m)^-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----")
service_account = re.compile(rb'"type"\s*:\s*"service_account"')
findings = set()

with tarfile.open(fileobj=sys.stdin.buffer, mode="r|*") as archive:
    for member in archive:
        if not (member.isfile() or member.issym() or member.islnk()):
            continue
        name = PurePosixPath(member.name).name.lower()
        if (name == ".env" or
            (name.startswith(".env.") and name != ".env.example") or
            name.endswith((".key", ".pfx", ".p12", ".jks", ".keystore")) or
            ("firebase-adminsdk-" in name and name.endswith(".json")) or
            (name.startswith(("firebase-service-account", "service-account")) and name.endswith(".json"))):
            findings.add(member.name)
            continue
        if not member.isfile():
            continue
        stream = archive.extractfile(member)
        if stream is None:
            raise RuntimeError("Unable to inspect release file")
        # A PEM private key starts with its header; JSON credentials are small.
        # Do not output file contents or retain exported credentials on disk.
        prefix = stream.read(65536 if name.endswith(".json") else 8192)
        if private_key.search(prefix) or (
            name.endswith(".json") and service_account.search(prefix)
            and b'"private_key"' in prefix
        ):
            findings.add(member.name)

if findings:
    print("Release image contains possible credential files:", file=sys.stderr)
    for path in sorted(findings):
        print(repr(path), file=sys.stderr)
    sys.exit(1)

print("Release image credential file check passed.")
