from unittest.mock import patch
import pytest

from syntrace_ai.assistant import comparison_read as cr, answer_generator as ag
from syntrace_ai.graph.query_engine import AccessContext

CTX = AccessContext("demo", ("QA",))
Q = "Which was resolved first, QA-1 or QA-2?"


def call(q=Q):
    return cr.answer(q, CTX, ag.KEY_RE, False)


def card(key, ctx):
    return dict(key=key, project="QA", url="https://example.invalid/"+key,
                created="2025-04-01T12:00:00Z", resolved="2025-04-01T15:00:00+02:00")


def test_tie_and_offset():
    with patch.object(cr.graph, "get_workitem_card", side_effect=card):
        assert call()["answer"].splitlines()[0].endswith("QA-1, QA-2")


def test_unknown_end_never_ranks():
    with patch.object(cr.graph, "get_workitem_card", side_effect=lambda k,c:dict(card(k,c),resolved=None)):
        assert call()["source"] == "partial"


@pytest.mark.parametrize("q", [
    "Which was resolved first, QA-1 or Z-2?",
    "Which was resolved first, QA-1 or QA-1?",
    "Which was resolved first according to comments only, QA-1 or QA-2?",
    "Which took longer in business days to resolve, QA-1 or QA-2?",
    "Which was resolved first, QA-1 or QA-2? Who was assigned?",
])
def test_no_classification_or_lookup(q):
    with patch.object(cr.semantic_plan, "classify_read") as model, patch.object(cr.graph,"get_workitem_card") as get:
        assert call(q) is None
        get.assert_not_called()
        model.assert_not_called()


def test_redacted_topic():
    turns = [(0, Q.replace("QA-2","[unavailable ticket]"), "", ["QA-1"])]
    assert cr.followup("Which was created last?", turns, ag.KEY_RE) is None


def test_fresh_topic_stops_memory():
    turns = [(0,Q,"",["QA-1","QA-2"]), (1,"What is the status of QA-3?", "", ["QA-3"])]
    assert cr.followup("Which was created last?", turns, ag.KEY_RE) is None


def test_indirect_excludes_shortcut_and_cycle():
    def edges(k,ctx):
        return [dict(relation="DEPENDS", key=n, outgoing=True) for n in
                {"QA-1":["QA-2","QA-3"],"QA-3":["QA-1","QA-2"]}[k]]
    with patch.object(cr.graph,"get_all_relations",side_effect=edges), patch.object(cr.graph,"get_workitem_card",side_effect=card):
        r=call("Does QA-1 indirectly depend on QA-2?")
        assert [x["key"] for x in r["links"]] == ["QA-1","QA-3","QA-2"]


@pytest.mark.parametrize("row", [dict(key="Z-1"),dict(key="QA-2",restricted=True)])
def test_hidden_neighbor_cannot_establish_absence(row):
    with patch.object(cr.graph,"get_all_relations",return_value=[dict(row,relation="DEPENDS",outgoing=True)]), patch.object(cr.graph,"get_workitem_card",side_effect=card):
        r=call("Show a dependency path from QA-1 to QA-2.")
        assert r["source"]=="partial" and r["links"]==[]
