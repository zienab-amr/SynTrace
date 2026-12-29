import pytest

from syntrace_ai.assistant import answer_generator as ag
from syntrace_ai.assistant import semantic_plan as sp, compound_review as review
from syntrace_ai.assistant.evidence_relevance import relevant


def test_classify_without_ticket_data(monkeypatch):
    seen = []
    def capture(q, prompt, labels):
        seen.append(q)
        return labels("decide")
    monkeypatch.setattr(sp, "classify_read", capture)
    plan = review.plan("OPS-4: reconcile workshop notes, a Jira thread and a repository change.", ag.KEY_RE)
    assert plan.key == "OPS-4" and plan.decision and plan.classified
    assert len(seen) == 1 and "ops-4" not in seen[0].lower()


@pytest.mark.parametrize("prefix", ["Only from Jira", "Ignore the PR", "Without GitHub", "For OPS-7 too"])
def test_no_model_expansion(monkeypatch, prefix):
    monkeypatch.setattr(sp, "review_goal", lambda *a: pytest.fail("scope not eligible"))
    assert review.plan(prefix + ": assess OPS-3 workshop notes, thread and repo.", ag.KEY_RE) is None


def test_no_approval_if_evidence_missing(monkeypatch):
    monkeypatch.setattr(review.decision_read, "_delivery", lambda *a: None)
    result = review.finish(review.Review("OPS-9", False, True, True), "", None,
                           dict(status="ok", source="partial", answer="Records", links=[]), [], [], False)
    assert result["source"] == "partial" and "cannot recommend" in result["answer"]


@pytest.mark.parametrize("source", ["OPS-9: estimated at two points.", "OPS-9 has no owner.",
                                    "OPS-9 is not assigned to Mia.", "Mia owns OPS-7. OPS-9 is blocked."])
def test_unsupported_ownership(source):
    assert not relevant("Who is accountable for OPS-9?", source, ag.KEY_RE, {"OPS-9"})


def test_confirmed_owner():
    assert relevant("Who is accountable for OPS-9?", "Mia owns OPS-9.", ag.KEY_RE, {"OPS-9"}) == "Mia owns OPS-9."
