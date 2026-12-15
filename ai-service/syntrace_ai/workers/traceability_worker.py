"""Tenant replication reader. Never use the snapshot as an employee-facing answer.

Run python -m syntrace_ai.workers.traceability_worker COMPANY for a read-only
bootstrap check. A projection store calls sync_once with its own checkpoint
and a compare-and-replace callback; only the store can advance a checkpoint.
"""
import os
import re
from dataclasses import dataclass, field
from uuid import UUID

import requests

IDENTITIES = {
    "requirements": ["companyId", "requirementId"],
    "versions": ["companyId", "requirementId", "sourceId", "sourceVersion", "evidenceId"],
    "jiraLinks": ["companyId", "linkId"],
    "githubLinks": ["companyId", "linkId"],
    "testCases": ["companyId", "testCaseId"],
    "testExecutions": ["companyId", "executionId"],
    "defectLinks": ["companyId", "linkId"],
    "deliveryDecisions": ["companyId", "decisionId"],
}
KINDS = tuple(k for k in IDENTITIES if k != "requirements")
SCOPE = ("projectId", "sourceId", "requirementId")
CONTRACT = dict(cursorType="int64", cursorScope="company", invalidationMode="authoritativeReplacement",
                requiresCompletePages=True, finalValidationRequired=True,
                requiresLifecycleRevisionForPinnedReads=True, currentAcceptance="liveSqlEvaluationRequired",
                impactAndCoverage="liveSqlEvaluationRequired", identities=IDENTITIES)


class FeedError(Exception):
    """Leave the store and its previous checkpoint untouched."""


class Suspended(FeedError):
    pass


class MissingCompany(FeedError):
    """Ask lifecycle to verify deletion. A missing route alone never permits purge."""


class Changed(FeedError):
    pass


class CursorAhead(Changed):
    pass


def require(ok):
    if not ok:
        raise FeedError("invalid or incomplete traceability response")


def integer(n):
    return type(n) is int and 0 <= n < 2**63


def valid_id(value):
    return (isinstance(value, str) and 0 < len(value) <= 450 and value.strip() == value
            and value.isprintable())


def guid(value):
    try:
        return isinstance(value, str) and UUID(value).int != 0 and str(UUID(value)) == value
    except ValueError:
        return False


@dataclass(frozen=True)
class Checkpoint:
    company: str
    cursor: int
    lifecycle: str

    def __post_init__(self):
        require(valid_id(self.company) and integer(self.cursor) and isinstance(self.lifecycle, str)
                and re.fullmatch(r"initial|[a-f0-9]{32}", self.lifecycle))


@dataclass
class Replacement:
    checkpoint: Checkpoint
    scopes: list = field(default_factory=list)
    requirements: list = field(default_factory=list, repr=False)
    availability: dict = field(default_factory=dict, repr=False)


class Backend:
    def __init__(self):
        self.origin = os.getenv("KNOWLEDGE_API_URL", "").rstrip("/")
        self.key = os.getenv("AI_API_KEY")
        require(self.key and re.fullmatch(r"https?://(?:backend|localhost|127\.0\.0\.1|\[::1\])(?::\d{1,5})?", self.origin))
        self.session = requests.Session()
        self.session.trust_env = False

    def close(self):
        self.session.close()

    def get(self, path, **params):
        try:
            response = self.session.get(self.origin + "/api/internal/traceability/" + path,
                                        params=params, headers={"X-Internal-Api-Key": self.key},
                                        timeout=(3, 25), allow_redirects=False)
            if response.status_code == 404 and path == "contract":
                raise MissingCompany
            if response.status_code == 403:
                raise Suspended
            if response.status_code == 409:
                conflict = response.json()
                require(isinstance(conflict, dict))
                code = conflict.get("code")
                if code == "traceability_cursor_ahead":
                    raise CursorAhead
                if code in ("traceability_lifecycle_changed", "traceability_snapshot_changed", "traceability_snapshot_busy"):
                    raise Changed
            if response.status_code != 200:
                raise FeedError("traceability HTTP " + str(response.status_code))
            return response.json()
        except (requests.RequestException, ValueError, RecursionError):
            raise FeedError("traceability transport failed") from None


def _scope(change):
    # A missing parent widens the invalidation, never invents a narrower scope.
    result = ()
    for key in SCOPE:
        value = change.get(key)
        if value is None:
            break
        require(valid_id(value) if key == "projectId" else guid(value))
        result += (value,)
    return result


class Reader:
    def __init__(self, backend, company, *, take=100, max_requests=50000, max_rows=250000):
        require(valid_id(company) and integer(take) and 1 <= take <= 100)
        self.backend, self.company = backend, company
        self.take, self.remaining, self.rows = take, max_requests, max_rows
        self.seen = set()

    def get(self, path, **params):
        self.remaining -= 1
        require(self.remaining >= 0)
        data = self.backend.get(path, companyId=self.company, **params)
        require(isinstance(data, dict) and data.get("companyId") == self.company
                and type(data.get("contractVersion")) is int and data["contractVersion"] == 1)
        key = "highWatermark" if path in ("contract", "changes") else "snapshotCursor"
        stamp = Checkpoint(self.company, data.get(key), data.get("lifecycleRevision"))
        if path == "contract":
            self.stamp = stamp
        elif stamp != self.stamp:
            raise Changed
        return data

    def validate(self):
        data = self.get("snapshot/validate", snapshotCursor=self.stamp.cursor,
                        lifecycleRevision=self.stamp.lifecycle)
        require(data.get("valid") is True)

    def items(self, page):
        rows = page.get("items")
        require(isinstance(rows, list) and len(rows) <= self.take and all(isinstance(x, dict) for x in rows))
        self.rows -= len(rows)
        require(self.rows >= 0)
        return rows

    def changes(self, after):
        scopes = set()
        while True:
            page = self.get("changes", after=after, take=self.take)
            rows = self.items(page)
            for change in rows:
                cursor = change.get("cursor")
                require(change.get("companyId") == self.company and integer(cursor) and after < cursor <= self.stamp.cursor)
                after = cursor
                scopes.add(_scope(change))
            require(integer(page.get("nextCursor")) and page["nextCursor"] == after
                    and page.get("hasMore") is (after < self.stamp.cursor))
            if not page["hasMore"]:
                break
            require(len(rows) == self.take)
        return [s for s in sorted(scopes) if not any(s[:n] in scopes for n in range(len(s)))]

    def pages(self, scope, kind=None, requirement=None):
        path = "snapshot/records" if kind else "snapshot"
        query = dict(zip(SCOPE, scope))
        if kind:
            query["kind"] = kind
        offset = 0
        while True:
            page = self.get(path, snapshotCursor=self.stamp.cursor, expectedLifecycleRevision=self.stamp.lifecycle,
                            take=self.take, offset=offset, **query)
            require(integer(page.get("offset")) and page["offset"] == offset and page.get("take") == self.take)
            if kind:
                require(all(page.get(k) == v for k, v in query.items()))
                require(all(page.get(k) == requirement[k] for k in ("sourceVersion", "evidenceId")))
            else:
                echo = page.get("scope")
                require(isinstance(echo, dict) and all(echo.get(k) == query.get(k) for k in SCOPE))
            rows = self.items(page)
            for row in rows:
                require(row.get("companyId", self.company) == self.company and guid(row.get("sourceId"))
                        and guid(row.get("requirementId")) and guid(row.get("evidenceId"))
                        and integer(row.get("sourceVersion")) and row["sourceVersion"] > 0)
                require(all(row.get(k) == v for k,v in zip(SCOPE, scope) if k != "projectId" or not kind or k in row))
                if not kind:
                    require(valid_id(row.get("projectId")))
                label = kind or "requirements"
                fields = IDENTITIES[label][1:]
                identity = (label,) + tuple(row.get(k) for k in fields)
                for key in fields:
                    if key == "linkId":
                        require(valid_id(row.get(key)))
                    elif key.endswith("Id"):
                        require(guid(row.get(key)))
                require(identity not in self.seen)
                self.seen.add(identity)
                yield row
            if "nextOffset" not in page:
                raise FeedError("missing pagination marker")
            if page["nextOffset"] is None:
                return
            offset += len(rows)
            require(len(rows) == self.take and integer(page["nextOffset"]) and page["nextOffset"] == offset)

    def read(self, previous):
        contract = self.get("contract")
        require(all(contract.get(k) == v and type(contract.get(k)) is type(v) for k,v in CONTRACT.items()))
        kinds = contract.get("recordKinds")
        require(isinstance(kinds, list) and all(isinstance(k,str) for k in kinds)
                and sorted(kinds) == sorted(KINDS))
        require(integer(contract.get("maxPageSize")) and contract["maxPageSize"] > 0)
        self.take = min(self.take, contract["maxPageSize"])
        if previous is None or previous.lifecycle != self.stamp.lifecycle or previous.cursor > self.stamp.cursor:
            scopes = [()]
        elif previous == self.stamp:
            return None
        else:
            scopes = self.changes(previous.cursor)
            require(scopes)
        batch = Replacement(self.stamp, scopes)
        pinned = dict(snapshotCursor=self.stamp.cursor, lifecycleRevision=self.stamp.lifecycle)
        for scope in scopes:
            for req in self.pages(scope):
                project = req["projectId"]
                if project not in batch.availability:
                    info = self.get("snapshot/availability", projectId=project, **pinned)
                    require(info.get("projectId") == project)
                    for source, states in (("jira", ("available","partial","notMapped","notConnected","notSynchronized")),
                                           ("github", ("available","partial","unavailable","notSynchronized"))):
                        require(isinstance(info.get(source),dict) and info[source].get("state") in states)
                    batch.availability[project] = info
                target = tuple(req[k] for k in SCOPE)
                records = {kind:list(self.pages(target, kind, req)) for kind in KINDS}
                require(any(v["evidenceId"] == req["evidenceId"] and v["sourceVersion"] == req["sourceVersion"]
                            for v in records["versions"]))
                batch.requirements.append((req,records))
        self.validate()
        return batch


def validate_current(backend, stamp):
    """Recheck the exact company, generation and int64 watermark before commit."""
    reader = Reader(backend, stamp.company, max_requests=1)
    reader.stamp = stamp
    reader.validate()


def sync_once(backend, company, previous, replace, **limits):
    """replace(previous, batch) must compare the checkpoint and apply atomically.

    Scope tuples are company-relative prefixes of (projectId, sourceId, requirementId).
    [()] means full replacement, including when the inventory is empty.
    """
    require(previous is None or (isinstance(previous, Checkpoint) and previous.company == company))
    start = previous
    for attempt in range(2):
        try:
            batch = Reader(backend, company, **limits).read(start)
        except Changed as conflict:
            if attempt:
                raise
            if isinstance(conflict, CursorAhead):
                start = None
            continue
        if batch is not None:
            replace(previous, batch)
        return batch


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description="Validate a traceability bootstrap without modifying Neo4j")
    parser.add_argument("company")
    args = parser.parse_args()
    backend = Backend()
    try:
        sync_once(backend, args.company, None, lambda _, batch: print("Validated requirements:", len(batch.requirements)))
    finally:
        backend.close()
