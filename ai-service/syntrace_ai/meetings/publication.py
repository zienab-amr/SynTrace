"""Reserve a reviewed draft and acknowledge verified publication results. Jira execution and its ledger belong to the backend."""
import hashlib
import json

from neo4j.exceptions import ConstraintError

from syntrace_ai import lifecycle
from syntrace_ai.graph.query_engine import get_driver
from syntrace_ai.meetings.errors import MeetingError
from syntrace_ai.meetings.meeting_notes import source_uid


def _current_draft(draft):
    children = json.loads(draft.get("subtasks") or "[]")
    return {
        "title": draft["title"], "description": draft.get("description"),
        "acceptance": draft.get("acceptance") or [], "jiraLabel": draft["jira_label"],
        "subtasks": [
            {"ordinal": i, "title": child["title"], "tag": child.get("tag"),
             "assignee": child.get("assignee")}
            for i, child in enumerate(children)
        ],
    }


def _digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def _proof_ids(identity, draft_id, issues=()):
    # Keep only tenant-scoped hashes outside the meeting, so deleting a source
    # cannot make the same publication, draft or issue available for reuse.
    tenant = identity["companyId"]
    site = identity["cloudId"].lower()
    keys = [["publication", identity["publicationId"].lower()], ["draft", draft_id]]
    for issue in issues:
        keys.extend([["id", site, issue["issueId"]], ["key", site, issue["issueKey"]]])
    return [_digest([tenant, *key]) for key in keys]


def _lock_draft(tx, source, draft_id, identity):
    tenant = identity["companyId"]
    project = identity["projectKey"].upper()
    uid = source_uid(tenant, source)
    # Lock before reading any mutable fields. Removing the temporary property
    # does not release the Neo4j write lock before commit/rollback.
    rows = list(tx.run("""
        MATCH (s:Source {uid:$uid, tenant_id:$tenant, project_key:$project})
              -[:HAS_ITEM]->(i:MeetingItem {uid:$item, tenant_id:$tenant, project_key:$project})
              -[:HAS_DRAFT]->(d:DraftTask {uid:$draft, tenant_id:$tenant, project_key:$project})
        WHERE i.source_uid=s.uid AND d.source_uid=s.uid AND s.source_id=$source
        SET s._publication_lock = true, d._publication_lock = true
        REMOVE s._publication_lock, d._publication_lock
        RETURN s.status AS meeting, i.status AS item, i.needs_review AS needs_review,
               elementId(d) AS node_id, properties(d) AS draft, EXISTS { (d)-[:PUBLISHED_AS]->() } AS linked
        LIMIT 2
        """, uid=uid, tenant=tenant, project=project, source=source,
        item=identity["itemId"], draft=draft_id))
    if not rows:
        raise MeetingError("draft not found", 404)
    if len(rows) != 1:
        raise MeetingError("ambiguous draft identity", 409)
    return rows[0]


def _verify_draft(row, identity, expected):
    d = row["draft"]
    if (row["meeting"] != "approved" or row["item"] != "approved" or row["needs_review"]
            or d.get("stale") or d.get("revision", 0) != identity["approvedRevision"]
            or _current_draft(d) != expected):
        raise MeetingError("approved draft changed or is unavailable", 409)


def _reserve(tx, source, draft_id, identity, expected):
    tenant = identity["companyId"]
    uid = source_uid(tenant, source)
    row = _lock_draft(tx, source, draft_id, identity)
    _verify_draft(row, identity, expected)
    d = row["draft"]
    parent = identity["parentIssueId"], identity["parentIssueKey"]
    stable = {k: v for k, v in identity.items() if k not in ("parentIssueId", "parentIssueKey")}
    stable.update(sourceId=source, draftId=draft_id)
    # The backend fingerprint covers its entire Jira plan. Independently bind
    # the exact reviewed content, including order, even on a replay.
    stable["draftHash"] = _digest(expected)
    encoded = json.dumps(stable, sort_keys=True)
    publication = identity["publicationId"].lower()
    existing = d.get("publication_id")
    published = d.get("status") == "published" or d.get("jira_key") or row["linked"]
    if existing is None:
        used = tx.run("MATCH (p:MeetingPublicationProof) WHERE p.uid IN $ids RETURN p.uid LIMIT 1",
                      ids=_proof_ids(identity, draft_id)).single()
        if used:
            raise MeetingError("publication already completed", 409)
        if (d.get("status") != "approved" or published or parent[0] is not None
                or d.get("publication_state") or d.get("publication_identity")):
            raise MeetingError("only a new approved unpublished draft can be reserved", 409)
    elif (existing != publication or d.get("publication_identity") != encoded
          or d.get("publication_state") != "reserved"):
        raise MeetingError("conflicting or finished publication", 409)
    elif d.get("status") not in ("approved", "published"):
        raise MeetingError("draft no longer approved", 409)

    old_parent = d.get("publication_parent_id"), d.get("publication_parent_key")
    if old_parent[0] is not None and old_parent != parent:
        raise MeetingError("publication parent changed", 409)
    if parent[0] is not None and not expected["subtasks"]:
        raise MeetingError("no subtask to resume", 409)
    if published and (not parent[1] or d.get("jira_key") != parent[1]):
        raise MeetingError("parent already published or inconsistent", 409)

    saved = tx.run("""
        MATCH (d:DraftTask {uid:$draft, tenant_id:$tenant, source_uid:$uid})
        WHERE elementId(d)=$node_id
        SET d.publication_id=$publication, d.publication_identity=$identity,
            d.publication_state='reserved', d.publication_parent_id=$parent_id,
            d.publication_parent_key=$parent_key,
            d.publication_reserved_at=coalesce(d.publication_reserved_at, datetime())
        RETURN d.publication_identity AS identity, d.publication_state AS state,
               d.publication_parent_id AS parent, d.publication_parent_key AS parent_key
        """, draft=draft_id, uid=uid, tenant=tenant, node_id=row["node_id"], publication=publication, identity=encoded,
        parent_id=parent[0], parent_key=parent[1]).single(strict=True)
    result = json.loads(saved["identity"])
    del result["draftHash"]
    return dict(result, state=saved["state"], parentIssueId=saved["parent"],
                parentIssueKey=saved["parent_key"])


def _complete(tx, source, draft_id, identity, issues):
    row = _lock_draft(tx, source, draft_id, identity)
    d = row["draft"]
    current = _current_draft(d)
    _verify_draft(row, identity, current)
    binding = dict(identity, sourceId=source, draftId=draft_id, draftHash=_digest(current))
    if (d.get("publication_id") != identity["publicationId"].lower()
            or d.get("publication_identity") != json.dumps(binding, sort_keys=True)
            or d.get("status") not in ("approved", "published")
            or d.get("publication_state") not in ("reserved", "completed")):
        raise MeetingError("no matching publication reservation", 409)
    if len(issues) != 1 + len(current["subtasks"]):
        raise MeetingError("incomplete or unexpected publication steps", 409)
    parent = issues[0]
    expected_parent = (parent["issueId"], parent["issueKey"])
    pinned = (d.get("publication_parent_id"), d.get("publication_parent_key"))
    # Only a parent-only plan can finish without a prior subtask reservation.
    if ((len(issues) > 1 or pinned != (None, None)) and pinned != expected_parent
            or d.get("jira_key") not in (None, parent["issueKey"])):
        raise MeetingError("publication parent changed", 409)
    result = dict(identity, sourceId=source, draftId=draft_id, state="completed", issues=issues)
    encoded = json.dumps(result, sort_keys=True)
    if d["publication_state"] == "completed":
        if d.get("publication_result") != encoded:
            raise MeetingError("publication results changed", 409)
        return json.loads(d["publication_result"])

    # The unique proof index fences overlapping plans even on different drafts.
    # The results and all claims commit together or roll back together.
    saved = tx.run("""
        MATCH (d:DraftTask) WHERE elementId(d)=$node
        UNWIND $proofs AS proof
        WITH d, proof ORDER BY proof
        CREATE (:MeetingPublicationProof {tenant_id:$tenant, uid:proof})
        WITH DISTINCT d
        SET d.publication_state='completed', d.publication_result=$result,
            d.publication_completed_at=datetime(), d.status='published',
            d.publication_parent_id=$parent_id, d.publication_parent_key=$parent_key,
            d.jira_key=$parent_key
        RETURN d.publication_result AS result
        """, node=row["node_id"], tenant=identity["companyId"], result=encoded,
        proofs=_proof_ids(identity, draft_id, issues), parent_id=parent["issueId"],
        parent_key=parent["issueKey"]).single(strict=True)
    return json.loads(saved["result"])


def _schema_ready(session):
    # A rolling deploy can bring the API up before ai-setup has run.
    return session.run("""
        SHOW CONSTRAINTS YIELD type, labelsOrTypes, properties
        WHERE type IN ['UNIQUENESS', 'NODE_PROPERTY_UNIQUENESS']
          AND ((labelsOrTypes = ['DraftTask'] AND properties = ['tenant_id', 'publication_id'])
            OR (labelsOrTypes = ['MeetingPublicationProof'] AND properties = ['uid']))
        RETURN count(DISTINCT labelsOrTypes) AS matches
        """).single(strict=True)["matches"] == 2


def _write(operation, source, draft_id, identity, payload):
    try:
        with get_driver().session() as session:
            if not _schema_ready(session):
                raise MeetingError("publication storage is not ready", 503)
            return lifecycle.execute_write(session, operation, source, draft_id, identity, payload)
    except ConstraintError as exc:
        raise MeetingError("publication identity already in use", 409) from exc


def reserve(source, draft_id, identity, expected):
    return _write(_reserve, source, draft_id, identity, expected)


def complete(source, draft_id, identity, issues):
    return _write(_complete, source, draft_id, identity, issues)
