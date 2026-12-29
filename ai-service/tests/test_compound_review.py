"""Contracts for compound reviews. Only synthetic data and local doubles."""
import pytest

from syntrace_ai.assistant import answer_generator as ag
from syntrace_ai.assistant import compound_review as review
from syntrace_ai.assistant import relation_language


def test_typed_subject():
    result = review.plan("Check PIX-9. Do the PR, comment and meeting agree? Which active blockers remain?", ag.KEY_RE)
    assert result.key == "PIX-9" and result.blockers


@pytest.mark.parametrize("extra", ["after April", "for PIX-7", "without GitHub", "meeting only",
                                   "who wrote it?", "exclude closed tickets", "for the sprint",
                                   "and its downstream dependencies"])
def test_do_not_collapse_other_intents(extra):
    assert review.plan("Contrast the PR, meeting and comment for PIX-9 " + extra, ag.KEY_RE) is None


def test_followup_is_not_project_wide():
    q = "Review BOX-8. What does it need?"
    assert ag._ticket_question_parts(q) == [q]
    other = "Review BOX-8. What does it cost for the project?"
    assert len(ag._ticket_question_parts(other)) == 2


def test_both_hops():
    assert relation_language.nested("what is blocking the blockers of @? ignore finished work on both hops").every_open
    assert not relation_language.nested("what is blocking the blockers of the blockers of @? ignore finished work on both hops")


def rows(s):
    return [dict(text=s)]


@pytest.mark.parametrize("display,expected", [(6, "reject permitted"), (15, "allow oversized"), (10, "agree")])
def test_risk_direction(display, expected):
    pair = review.file_limits(rows(f"The UI shows a download limit of {display} MB."),
                              rows("The approved download limit is 10 MB."))
    assert expected in review._risk(pair, False)


@pytest.mark.parametrize("other", ["Upload limit displayed 5 MB", "Download limit displayed 5 Mb",
                                   "Minimum download limit displayed 5 MB", "UI download limit 6 MB or 8 MB",
                                   "UI download limit 5 GB", "Draft UI download limit 6 MB"])
def test_no_unsupported_inference(other):
    assert review.file_limits(rows(other), rows("The approved download limit is 10 MB.")) is None


def test_no_model_facts(monkeypatch):
    monkeypatch.setattr(ag, "_complete", lambda *a, **k: '{"probe":"gap","claim":"It shipped at 77 MB."}')
    result = review._probe("Verify", (10, 8, "MB", False), False)
    assert "77" not in result and "shipped" not in result and "rejection" in result


def test_missing_blockers_and_denied_code_are_partial(monkeypatch):
    monkeypatch.setattr(review.decision_read, "_delivery", lambda *a: None)
    monkeypatch.setattr(review.structured_read, "_open_blockers", lambda *a: None)
    result = review.finish(review.Review("BOX-8", True, False), "", None,
                           dict(status="ok", source="ticket", answer="Verified records", links=[]), [], [], False)
    assert result["source"] == "partial"
    assert "could not be verified" in result["answer"] and "No unfinished" not in result["answer"]


def test_cross_issue_evidence_is_not_bound(monkeypatch):
    from syntrace_ai.graph import query_engine as graph
    from syntrace_ai.graph.query_engine import AccessContext
    ctx = AccessContext("t", ("BOX",), can_read_meetings=False)
    monkeypatch.setattr(graph, "get_workitem_card", lambda *a: dict(key="BOX-8", summary="Task", status="Open", url=""))
    monkeypatch.setattr(graph, "find_comments", lambda *a, **kw: rows("OTHER-9 secret"))
    monkeypatch.setattr(review.decision_read, "_delivery", lambda *a: None)
    result = ag._ticket_meeting_report("BOX-8 comment meeting PR", ctx, review=review.Review("BOX-8", False, False))
    assert "secret" not in result["answer"] and result["source"] == "partial"
