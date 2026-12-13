"""Reserve a reviewed draft. Jira execution and its ledger belong to the backend."""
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


def _reserve(tx, source, draft_id, identity, expected):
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
    row = rows[0]
    d = row["draft"]
    if (row["meeting"] != "approved" or row["item"] != "approved" or row["needs_review"]
            or d.get("stale") or d.get("revision", 0) != identity["approvedRevision"]
            or _current_draft(d) != expected):
        raise MeetingError("approved draft changed or is unavailable", 409)

    parent = identity["parentIssueId"], identity["parentIssueKey"]
    stable = {k: v for k, v in identity.items() if k not in ("parentIssueId", "parentIssueKey")}
    stable.update(sourceId=source, draftId=draft_id)
    # The backend fingerprint covers its entire Jira plan. Independently bind
    # the exact reviewed content, including order, even on a replay.
    stable["draftHash"] = hashlib.sha256(json.dumps(expected, sort_keys=True).encode()).hexdigest()
    encoded = json.dumps(stable, sort_keys=True)
    publication = identity["publicationId"].lower()
    existing = d.get("publication_id")
    published = d.get("status") == "published" or d.get("jira_key") or row["linked"]
    if existing is None:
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


def _schema_ready(session):
    # A rolling deploy can bring the API up before ai-setup has run.
    return session.run("""
        SHOW CONSTRAINTS YIELD type, labelsOrTypes, properties
        WHERE type IN ['UNIQUENESS', 'NODE_PROPERTY_UNIQUENESS']
          AND labelsOrTypes = ['DraftTask'] AND properties = ['tenant_id', 'publication_id']
        RETURN count(*) AS matches
        """).single(strict=True)["matches"] > 0


def reserve(source, draft_id, identity, expected):
    try:
        with get_driver().session() as session:
            if not _schema_ready(session):
                raise MeetingError("publication storage is not ready", 503)
            return lifecycle.execute_write(session, _reserve, source, draft_id, identity, expected)
    except ConstraintError as exc:
        raise MeetingError("publication identity already in use", 409) from exc
