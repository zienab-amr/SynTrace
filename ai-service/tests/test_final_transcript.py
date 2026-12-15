import json

import pytest

from syntrace_ai.api import ai_service as api
from syntrace_ai.meetings import final_transcript as final, meeting_agent, meeting_notes as mn
from syntrace_ai.meetings.errors import MeetingError
from test_live_operations import room, paged, key, pytestmark as neo4j_only


def collect(a, b, *, kind="requirement", owners=(None, None), dates=(None, None)):
    source = dict(text="first\nsecond", segment_ids=["a", "b"], transcript_through=2)

    def read(text, meta):
        i = int(text == "second")
        return [dict(type=kind, text=(a, b)[i], lines=[1], owner=owners[i],
                     due=dates[i], needs_review=False)], 0

    items, _ = final.extract(source, 6, read, {})
    for item in items:
        item["id"] = mn.item_uid("s", item)
    final.flag_conflicts(items)
    return items


@pytest.mark.parametrize("left,right", [
    ("Enable guest checkout", "Disable guest checkout"),
    ("Allow external sharing", "Do not allow external sharing"),
    ("Enable guest checkout", "Don't enable guest checkout"),
    ("تفعيل تسجيل الضيوف", "تعطيل تسجيل الضيوف"),
    ("مهلة الانتظار ٥ دقائق", "مهلة الانتظار ١٠ دقائق"),
    ("Session timeout 10 minutes", "Session timeout 30 minutes"),
])
def test_competing_claims_need_review(left, right):
    items = collect(left, right)
    assert len(items) == 2
    assert all(i["needs_review"] and not meeting_agent.draftable_item(i) for i in items)


@pytest.mark.parametrize("fields", [dict(owners=("Sam", "May")), dict(dates=("Monday", "Tuesday"))])
def test_same_action_different_responsibility(fields):
    items = collect("Send the report", "Send the report", kind="action_item", **fields)
    assert len({i["id"] for i in items}) == 2
    assert all(i["needs_review"] for i in items)


def test_repeat_merges_references_without_confusing_other_subjects():
    item, = collect("Export invoices", "Export invoices.")
    assert item["lines"] == [1, 2] and item["segment_ids"] == ["a", "b"]
    assert not any(i["needs_review"] for i in collect("Enable exports", "Disable imports"))
    assert not any(i["needs_review"] for i in collect("Upload limit 10 MB", "Download limit 30 MB"))
    assert not any(i["needs_review"] for i in collect("Enable emails", "Do not disable emails"))
    with pytest.raises(MeetingError):
        final.extract(dict(text="A\nB", segment_ids=["a", "a"], transcript_through=2), 5, None, {})


@neo4j_only
def test_sealed_review(paged, monkeypatch):
    r = paged
    op = key()
    ack = r.send("end", op, transcriptRef=r.ref, captureIncomplete=True).json()
    assert ack["transcriptMode"] == "paged-v1" and ack["transcriptThroughSequence"] == 17
    assert len(r.jobs) == 1
    uid, job = r.jobs[0]
    source_id = ack["sourceId"]
    ctx = api._meeting_ctx(r.tenant, [r.project])
    ids = mn.run_query("MATCH (s:Source {uid:$u}) RETURN s.segment_ids AS ids", u=uid)[0]["ids"]
    assert len(ids) == 17
    monkeypatch.setattr(mn, "part_chars", lambda: 1800)
    monkeypatch.setattr(mn, "suggest_links", lambda *args: None)
    monkeypatch.setattr(mn.requirement_writer, "write", lambda *args: None)
    monkeypatch.setattr(mn, "_submit", lambda *args: None)

    def model(prompt):
        rows = [(1, "requirement", "Enable guest checkout"), (4, "decision", "Export invoices"),
                (12, "decision", "Export invoices"), (13, "action_item", "Schedule review"),
                (17, "requirement", "Disable guest checkout")]
        return json.dumps({"items": [dict(type=k, text=t, evidence=f"Evidence on row {i}.")
                                     for i, k, t in rows if f"Evidence on row {i}." in prompt]})

    def plan(items, *args):
        keys = [i["id"] for i in items]
        return dict(scope=dict(agreed=keys), drafts=[dict(item_id=items[0]["id"])]), None

    monkeypatch.setattr(meeting_agent, "analyze", plan)
    mn.process_job(uid, job, llm=model)
    mn.process_job(uid, job, llm=lambda _: pytest.fail("completed job replay"))
    result = api._meeting_response(mn.get_source(ctx, source_id), "review")
    assert result["captureIncomplete"] and result["status"] == "pending_review"
    assert len(result["items"]) == 4
    conflicts = [i for i in result["items"] if i["relation"] == "conflict"]
    assert len(conflicts) == 2 and all(i["needsReview"] and not i["drafts"] for i in conflicts)
    assert set(result["scope"]["open"]) == {i["id"] for i in conflicts}
    decision, = [i for i in result["items"] if i["type"] == "decision"]
    assert decision["evidenceSegments"] == [
        dict(segmentId=ids[i-1], sequenceNumber=i) for i in (4, 12)]
    drop, = [i["id"] for i in conflicts if i["text"].startswith("Disable")]
    kept = [i["id"] for i in result["items"] if i["id"] != drop]
    reviewed = mn.review_source(ctx, source_id, approve=kept, delete=[drop], reviewer="reviewer")
    assert reviewed["source"]["status"] == mn.APPROVED and len(reviewed["items"]) == 3
    survivor, = [i for i in reviewed["items"] if i["text"] == "Enable guest checkout"]
    assert not survivor["needs_review"] and not survivor["relation_note"]
    assert survivor["uid"] in reviewed["source"]["scope"]["agreed"]
