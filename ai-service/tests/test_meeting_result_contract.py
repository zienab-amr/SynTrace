"""The .NET validator and Flutter both require a flat list of strings."""
import pytest

from syntrace_ai.api.ai_service import _meeting_response, _stated_criteria


def test_stated_acceptance_keeps_evidence_and_does_not_mutate_graph_values():
    entry = {"criterion": "Download PDF", "quote": "محتاج أحمل الفاتورة PDF"}
    note = {"source_id": "demo", "source_type": "online", "title": "Demo",
            "meeting_date": "2026-12-29", "project_key": "BILL", "status": "pending_review"}
    item = {"uid": "one", "type": "requirement", "text": "Download PDF", "evidence": entry["quote"],
            "owner": None, "due": None, "needs_review": False, "status": "pending", "links": [],
            "acceptance_said": [entry, "Earlier text"], "acceptance_suggested": ["Add a date"]}
    view = _meeting_response({"source": note, "items": [item]}, "test")["items"][0]
    assert view["acceptanceSaid"] == ["Download PDF — “محتاج أحمل الفاتورة PDF”", "Earlier text"]
    assert view["acceptanceSuggested"] == ["Add a date"]
    assert item["acceptance_said"][0] is entry
    assert _stated_criteria(None) == []
    assert _stated_criteria([dict(criterion="PDF", quote="PDF")]) == ["PDF"]


@pytest.mark.parametrize("entry", [None, 5, {"quote": "x"}, {"criterion": "a", "quote": " "}])
def test_malformed_stated_criteria_are_never_silently_accepted(entry):
    with pytest.raises(ValueError):
        _stated_criteria([entry])


def test_rejection_counters_exclude_quotes_and_never_echo_unrecognized_reasons():
    from syntrace_ai.meetings.meeting_notes import _rejection_counts

    meta = {"rejected": [{"reason": "evidence not found in the source", "text": "private"},
                         {"reason": "unknown type", "evidence": "private"},
                         {"reason": "private"}]}
    assert _rejection_counts(meta, 4) == {"evidence": 1, "type": 1, "other": 2}
    assert _rejection_counts({}, 0) == {}
