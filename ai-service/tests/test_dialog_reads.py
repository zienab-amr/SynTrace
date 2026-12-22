from unittest.mock import patch

import pytest

from syntrace_ai.assistant import answer_generator as ag, conversation, structured_read
from syntrace_ai.graph import query_engine as graph

CTX = graph.AccessContext("lab", ("OPS",))
CARD = dict(key="OPS-5", status="Open", project="OPS", url="jira", assignee="Dev")


@pytest.mark.parametrize("q", [
    "Who replaced Alia on OPS-5? What was the date of the transfer?",
    "Who took over OPS-5 from Alia? What was the date?",
    "Who succeeded Alia on OPS-5? When exactly was that?",
])
def test_no_transfer_no_date(q):
    with patch.object(graph, "people_snapshot", return_value=CARD), \
            patch.object(graph, "get_assignment_history", return_value=[
                {"from": "Liam", "to": "Dev", "at": "2025-01-02T00:00:00Z"}]), \
            patch.object(ag, "_complete", side_effect=AssertionError("unrelated follow-up")):
        result = ag.generate_answer_result(q, CTX)
    assert "can't verify" in result["answer"] and "2025" not in result["answer"]


@pytest.mark.parametrize("restricted", [False, True])
def test_filtered_empty_and_restricted(restricted):
    edge = dict(relation="BLOCKS", outgoing=False, key="OPS-8", restricted=restricted,
                status="Resolved", assignee="Private", url="other")
    other = dict(CARD, key="OPS-8", status="Resolved", status_category="done", assignee="Private")
    with patch.object(graph, "get_workitem_card", side_effect=[CARD, other]), \
            patch.object(graph, "get_all_relations", return_value=[edge]):
        result = ag.generate_answer_result("What blocks OPS-5? Skip closed ones.", CTX)
    assert ("can't verify" if restricted else "No unfinished") in result["answer"]
    assert "Private" not in str(result) and "OPS-8" not in str(result)


def test_mixed_clauses_do_not_read_denied_ticket():
    with patch.object(ag, "_ticket_field_answer", return_value=dict(
            answer="OPS-5 has status Open", links=[dict(key="OPS-5", url="jira")])) as read:
        result = ag._mixed_ticket_reads("Status of OPS-5? Who owns SEC-66?", CTX)
    assert read.call_count == 1 and "SEC" not in read.call_args[0][0]
    assert "unavailable" in result["answer"] and "SEC" not in str(result)


def test_memory_uses_reference_not_old_answer():
    turns = [(0, "Who replaced Bo on OPS-5?", "Invented 2099-11-11", ["OPS-5"])]
    assert conversation.standalone("When did that happen?", turns) == turns[0][1]
    turns.append((1, "When did that happen?", "unknown", ["OPS-5"]))
    assert conversation.standalone("What about OPS-8?", turns) == "Who replaced Bo on OPS-8?"
    safe = conversation.authorized_references(turns, graph.AccessContext("lab", ("OTHER",)))
    assert "OPS-5" not in conversation.standalone("When did that happen?", safe, complete=lambda _: "")


def test_multiple_subjects_never_choose_first():
    turns = [(0, "OPS-1 and OPS-2", "", ["OPS-1", "OPS-2"])]
    assert conversation._ticket_continuation("Who owns it now?", turns) is None


def test_ordinary_question_must_not_take_person_from_history():
    turns = [(0, "Who owns OPS-2?", "", ["OPS-2"])]
    assert conversation._ticket_continuation("Who owns it now and what changed?", turns) is None


@pytest.mark.parametrize("q", [
    "Which issues block OPS-5? Exclude closed ones unless reopened.",
    "Who owns OPS-5 and SEC-6?",
    "Does OPS-5 block anything? Exclude completed issues.",
])
def test_no_wrong_direction_or_partial_filter(q):
    with patch.object(graph, "get_workitem_card", side_effect=AssertionError("unexpected read")):
        assert structured_read.structured(q, CTX, ag.KEY_RE, False) is None
