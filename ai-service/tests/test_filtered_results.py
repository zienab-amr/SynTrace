"""Filtered relation results must remain distinct from the issue being queried."""
import pytest

from syntrace_ai.assistant import answer_generator as ag, conversation as conv, structured_read as sr
from syntrace_ai.graph import query_engine as g


CTX = g.AccessContext("acme", ("OPS",))
QUESTION = "Which issues block OPS-18? Omit resolved work."


def card(key):
    return dict(key=key, project="OPS", url="https://example.invalid/" + key,
                status="Review", status_category="indeterminate", assignee="Rey")


def history(monkeypatch, peers, grants=CTX):
    root = card("OPS-18")
    rows = [dict(card(k), relation="BLOCKS", outgoing=False) for k in peers]
    monkeypatch.setattr(g, "get_all_relations", lambda *args: rows)
    monkeypatch.setattr(g, "get_workitem_card", lambda k, ctx: card(k))
    result = sr._relationships(root["key"], CTX, [root], False, False, True)
    return conv.authorized_references(conv.from_history([(QUESTION, result["answer"])]), grants)


@pytest.mark.parametrize("peers", [[], ["OPS-9", "OPS-7"]])
def test_no_singular_referent(monkeypatch, peers):
    turns = history(monkeypatch, peers)
    asked = conv.standalone("Who owns it?", turns)
    result = ag.generate_answer_result(asked, CTX)
    assert result["source"] == "partial" and not result["links"]
    assert "OPS-" not in result["answer"]


def test_selection_survives_text_history_and_rechecks_access(monkeypatch):
    turns = history(monkeypatch, ["OPS-9"])
    assert conv.standalone("What's its status?", turns) == "What is the status of OPS-9?"
    assert "OPS-9" in conv.standalone("مين ماسكها؟", turns)
    assert conv.standalone("Who owns OPS-18?", turns) == "Who owns OPS-18?"
    revoked = history(monkeypatch, ["OPS-9"], g.AccessContext("acme", ()))
    assert "OPS-" not in conv.standalone("Who owns it?", revoked)


@pytest.mark.parametrize("answer", ["", "Not enough evidence.", "Unfinished blockers of OPS-18:\nOPS-9 blocks OPS-18"])
def test_failed_or_truncated_history_cannot_select_root(answer):
    turns = conv.authorized_references(conv.from_history([(QUESTION, answer)]), CTX)
    assert isinstance(conv.standalone("Who owns it?", turns), conv.UnresolvedReference)


def test_missing_summary_does_not_expose_denied_url():
    item = g.build_item("ALT-7", None, "Open", "private", "Lee", "ALT", {"OPS"})
    assert item["restricted"] and not item["url"] and "Lee" not in str(item)


@pytest.mark.parametrize("missing", ["url", "category", "status", "assignee"])
def test_incomplete_record_is_not_assumed_complete(monkeypatch, missing):
    row = dict(card("OPS-9"), category="new", summary=None)
    row[missing] = None
    monkeypatch.setattr(g, "run_query", lambda *args, **kwargs: [row])
    assert g.get_workitem_card("OPS-9", CTX, fields_only=True)["incomplete"]


def test_partial_aggregate_on_failed_child(monkeypatch):
    monkeypatch.setattr(ag, "_keyless_question_result", lambda *a, **kw:
                        dict(status="search_unavailable", answer="Cannot read.", links=[]))
    monkeypatch.setattr(ag, "_offer_parts", lambda *a: None)
    assert ag._compound_result(["Owner"], CTX)["source"] == "partial"


def test_unknown_or_truncated_edges_never_establish_absence(monkeypatch):
    root = card("OPS-18")
    for rows in (None, [dict(relation="BLOCKS", outgoing=None)], [{}] * g.MAX_RESULTS):
        monkeypatch.setattr(g, "get_all_relations", lambda *a: rows)
        assert sr._relationships("OPS-18", CTX, [root], False, False, True) is None
