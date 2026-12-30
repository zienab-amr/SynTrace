"""No network or model required. Exercise sealed segments through the actual extraction API."""
import json
from unittest.mock import Mock

import pytest

from syntrace_ai.meetings import final_transcript as final, meeting_agent as agent, meeting_notes as mn

ROWS = ["May: لازم نعمل deploy على staging قبل العرض.",
        "Alex: Members must be able to print their receipts. Dan will test printing on Monday.",
        "Sam: لازم نعمل deploy على staging قبل العرض."]


def extract(monkeypatch, *raws, rows=ROWS):
    monkeypatch.setenv("MEETING_EXTRACT_PROVIDER", "ollama")
    src = dict(text="\n".join(rows), segment_ids=[f"s{n}" for n in range(len(rows))],
               transcript_through=len(rows))
    meta = {}
    model = Mock(return_value=json.dumps(dict(summary="Printing and staging.", items=raws)))

    def read(text, info):
        return mn.extract_items(text, "APP", "online", "Review", "2026-12-29", llm=model, meta=info)

    items, bad = final.extract(src, 6000, read, meta)
    agent.attach_speakers(items, src["text"])
    model.assert_called_once()
    return items, bad, meta, model.call_args.args[0]


def test_mixed_segments_exact_evidence_and_repeated_phrase(monkeypatch):
    items, bad, meta, prompt = extract(monkeypatch,
        dict(span=2, anchor="print their receipts", type="requirement", text="Members can print receipts."),
        dict(span=3, anchor="test printing on Monday", type="action_item", text="Dan tests printing.",
             owner="Dan", due="Monday"),
        dict(span=4, anchor="deploy على staging", type="action_item", text="Deploy to staging.",
             owner="Sam", due="Wednesday"))
    assert bad == 0 and len(items) == 3
    assert all(label not in prompt for label in ("May:", "Alex:", "Sam:"))
    assert meta["summary"] == "Printing and staging." and meta["span_version"]
    feature, test, deploy = items
    assert feature["evidence"] == "Members must be able to print their receipts."
    assert (test["owner"], test["due"], test["speaker"]) == ("Dan", "Monday", "Alex")
    assert test["lines"] == [2] and test["segment_ids"] == ["s1"]
    assert deploy["owner"] is deploy["due"] is None
    assert deploy["speaker"] == "Sam" and deploy["segment_ids"] == ["s2"]
    assert deploy["evidence"] == ROWS[2].split(": ")[1]


@pytest.mark.parametrize("key,anchor", [
    (0, "print their receipts"), (5, "test printing"), (True, "deploy على staging"),
    (3, "print their receipts"), (2, "invented feature"), (2, "Members"), (2, None),
    (2, "print their receipt"), (2, "print ... receipts"), ([], "test printing")])
def test_reject_bad_index_or_anchor_even_with_supplied_evidence(monkeypatch, key, anchor):
    items, bad, meta, _ = extract(monkeypatch, dict(type="requirement", text="Can export.",
        span=key, anchor=anchor, evidence="Members must be able to print their receipts."))
    assert not items and bad == 1
    assert mn._rejection_counts(meta, bad) == {"evidence": 1}


def test_reject_masks_blame_and_malformed_types(monkeypatch):
    items, bad, meta, _ = extract(monkeypatch,
        dict(type="action_item", text="Call the office.", span=1, anchor="Call the office"),
        dict(type="action_item", text="File the report.", span=2, anchor="File the report"),
        dict(type=[], text="File the report.", span=2, anchor="File the report"),
        rows=["A: Call the office on [NUMBER].", "B: File the report because he is lazy."])
    assert not items and bad == 3
    assert mn._rejection_counts(meta, bad) == {"evidence": 1, "judgement": 1, "type": 1}


def test_legacy_read_for_pasted_or_oversized_transcripts(monkeypatch):
    monkeypatch.setenv("MEETING_EXTRACT_PROVIDER", "ollama")
    for meta, text in [({}, ROWS[1]), ({"paged": True}, "A: " + "word " * 110 + ROWS[1])]:
        model = Mock(return_value=json.dumps(dict(items=[dict(type="requirement", text="Allow printing.",
            evidence="Members must be able to print their receipts.")])))
        items, bad = mn.extract_items(text, "APP", "online", "Test", None, llm=model, meta=meta)
        assert not bad and len(items) == 1 and "span_version" not in meta


def test_redacted_counts_across_windows():
    meta = {}
    def read(text, info):
        info["rejected"] = [{"reason": "no text", "evidence": "private"}]
        return [], 1
    _, bad = final.extract(dict(text="first\nsecond", segment_ids=["a", "b"], transcript_through=2), 6, read, meta)
    assert mn._rejection_counts(meta, bad) == {"empty": 2} and "private" not in str(meta)


@pytest.mark.parametrize("part", ["out_of_scope", "open"])
def test_withhold_unsettled_drafts_on_first_pass_and_retry(monkeypatch, part):
    monkeypatch.setattr(agent, "project_tags", lambda *a: [])
    monkeypatch.setattr(agent, "tag_owners", lambda *a: {})
    items = [dict(type="requirement", text=t, id=t) for t in ("Print receipts", "Save reports")]
    model = Mock(side_effect=[
        json.dumps(dict(scope={part: ["I1"]}, drafts=[{"for": "I1", "title": "Print receipts"}])),
        json.dumps(dict(drafts=[{"for": "I1", "title": "Print receipts"}, {"for": "I2", "title": "Save reports"}]))])
    result = agent.plan(items, None, "APP", {}, model)
    assert [d["item_id"] for d in result["drafts"]] == ["Save reports"]


def test_explicitly_excluded_work_cannot_become_a_task_or_draft(monkeypatch):
    items, bad, _, _ = extract(monkeypatch,
        dict(span=1, anchor="Passwordless login", type="action_item", text="Build passwordless login."),
        rows=["Sam: Passwordless login is out of scope."])
    assert not bad
    item, = items
    assert item["type"] == "decision" and item["needs_review"] and not agent.draftable_item(item)
    item["id"] = "d1"
    analysis = dict(scope={"agreed": ["d1"]}, drafts=[{"item_id": "d1"}])
    final.review_scope(items, analysis)
    assert analysis["scope"] == dict(agreed=[], out_of_scope=["d1"], open=[])
    assert not analysis["drafts"]
    assert final.checked_summary(items, analysis["scope"]) == "Passwordless login is out of scope."


def test_checked_summary_includes_every_checked_commitment_and_owner():
    items = [dict(id="r", type="requirement", text="Guests can print receipts."),
             dict(id="a", type="action_item", text="Check printing", owner="Dan", due="Tuesday"),
             dict(id="d", type="decision", text="Enable SMS")]
    summary = final.checked_summary(items, {"out_of_scope": ["d"]})
    assert all(word in summary for word in ("print receipts", "Check printing", "Dan", "Tuesday", "Out of scope", "SMS"))
    assert final.checked_summary([], {}) is None
    assert final.checked_summary(items * 3, {}) is None


@pytest.mark.parametrize("line", ["Is this out of scope?", "Printing is not out of scope.", "هل ده خارج النطاق؟",
                                 "ده مش خارج النطاق", "If billing is out of scope", "What is out of scope?"])
def test_ambiguous_scope_is_not_forced(line):
    assert not final.explicit_exclusion(line)


def test_cumulative_room_uses_same_references_and_suppresses_speculation(monkeypatch):
    from test_live_session import CTX, service, model
    room = service(model([]))
    submit = Mock()
    room.submit = submit
    room.start(CTX, "room-a", "SYNT", "Review")
    text = ("May: فيه عطل في البحث، لازم نصلح المشكلة.\n"
            "Dan: You can try a different tool.\n"
            "Alex: The meeting was long.\n"
            "John: هيكون عنده وقت أكتر.")
    room.end(CTX, "room-a", transcript=text)
    assert submit.call_args.kwargs["live_session"] is True
    info = dict(live_session=True)
    monkeypatch.setenv("MEETING_EXTRACT_PROVIDER", "ollama")
    proposals = [
        dict(span=1, anchor="فيه عطل في البحث", type="blocker", text="Search is broken."),
        dict(span=2, anchor="try a different tool", type="action_item", text="Try a different tool."),
        dict(span=3, anchor="meeting was long", type="open_question", text="Will the meeting be short?"),
        dict(span=4, anchor="هيكون عنده وقت", type="requirement", text="The system must be faster.")]
    items, bad = mn.extract_items(text, "SYNT", "online", "Review", None,
                                  llm=lambda p: json.dumps({"items": proposals}), meta=info)
    assert info["span_version"] and mn._rejection_counts(info, bad) == {"commitment": 3}
    item, = items
    assert item["type"] == "action_item" and "Fix" in item["text"]
    assert item["lines"] == [1] and item["evidence"] == text.splitlines()[0].split(": ")[1]


@pytest.mark.parametrize("quote", ["We must not fix this until approval.", "The installation is blocked.",
                                   "مش لازم نصلح المشكلة دلوقتي."])
def test_no_task_from_a_negation_or_plain_blocker(quote):
    item = dict(type="blocker", text="Installation is blocked.", evidence=quote)
    assert final.check_commitment(item) and item["type"] == "blocker"


def test_repair_omitted_scope_and_draft_only_from_direct_clear_agreement(monkeypatch):
    monkeypatch.setattr(agent, "project_tags", lambda *a: [])
    monkeypatch.setattr(agent, "tag_owners", lambda *a: {})
    rows = ["A: We agreed that guests must be able to print receipts.",
            "B: The kiosk is offline.", "C: SMS delivery is out of scope."]
    items, bad, _, _ = extract(monkeypatch,
        dict(span=1, anchor="guests must be able", type="requirement", text="Guests can print receipts."),
        dict(span=2, anchor="kiosk is offline", type="blocker", text="The kiosk is offline."), rows=rows)
    assert not bad
    for n, i in enumerate(items):
        i.update(id=str(n), relation="new", clarity="clear",
                 explicit_agreement=final.explicit_agreement(i, "\n".join(rows)))
    assert items[0]["explicit_agreement"] and not items[1]["explicit_agreement"]
    provider = Mock(return_value=json.dumps({"scope": {"agreed": ["I2"]}, "drafts": []}))
    result = agent.plan(items, None, "APP", {}, provider)
    assert set(result["scope"]["agreed"]) == {"0", "1"}
    assert provider.call_count == 2 and "Explicitly agreed" in provider.call_args.args[0]
    draft, = result["drafts"]
    assert draft["item_id"] == "0" and draft["title"] == items[0]["text"]
    assert not draft["subtasks"] and not draft["acceptance"]
    for part in ("open", "out_of_scope"):
        reply = json.dumps({"scope": {part: ["I1"]}, "drafts": [{"for": "I1", "title": "Print"}]})
        result = agent.plan(items, None, "APP", {}, lambda p: reply)
        assert not result["drafts"] and not result["scope"]["agreed"]
    for change in (dict(relation="conflict"), dict(clarity="unclear"), dict(needs_review=True),
                   dict(explicit_agreement=False), dict(relation="existing")):
        result = agent.plan([dict(items[0], **change)], None, "APP", {}, lambda p: "{}")
        assert not result["drafts"] and not result["scope"]["agreed"]


@pytest.mark.parametrize("quote,other", [
    ("We agreed that guests can print receipts if funding clears.", ""),
    ("We agreed not to print receipts.", ""), ("We agreed to print receipts?", ""),
    ("Guests can print receipts.", ""), ("We agreed to print receipts.", "B: Cancel printing receipts."),
    ("We agreed to print receipts.", "B: Printing receipts is out of scope."),
    ("We agreed to send receipts.", ""), ("We agreed that customers can delete receipts.", "")])
def test_ambiguous_changed_or_invented_agreement_is_not_repaired(quote, other):
    item = dict(type="requirement", evidence=quote, text="Guests can print receipts.")
    assert not final.explicit_agreement(item, "A: " + quote + "\n" + other)
