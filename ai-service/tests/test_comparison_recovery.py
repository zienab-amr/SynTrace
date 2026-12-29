"""Regression coverage for scoped comparison planning and bounded provider waits."""
from unittest.mock import patch

import pytest

from syntrace_ai.assistant import answer_generator as ag, comparison_read as cr, conversation
from syntrace_ai.assistant import graph_agent as ga
from syntrace_ai.graph.query_engine import AccessContext


@pytest.mark.parametrize("text,expected", [
    ("anhi wa7da et7allet el awel @ wala @", cr.Read.FIRST),
    ("meen etfata7et el a5er @ wala @", cr.Read.LATE),
    ("which of @ or @ got resolved sooner", cr.Read.FIRST),
    ("which of @ and @ took less time to resolve", cr.Read.SHORT),
    ("of @ and @ which was logged earliest", cr.Read.EARLY),
    ("بين @ و @ مين خدت وقت أطول", cr.Read.LONG),
    ("which got resolved sooner according to meeting notes @ and @", None),
    ("which issue was not resolved earlier @ or @", None),
    ("who was assigned to @ and @ first", None),
])
def test_comparison_slots(text, expected):
    with patch.object(cr.semantic_plan, "classify_read", side_effect=AssertionError):
        assert cr.choose(text) == expected


@pytest.mark.parametrize("direction", ["from QA-3 to QA-8", "to QA-8 from QA-3"])
def test_path_order_comes_from_prepositions(direction):
    ctx = AccessContext("t", ("QA",))
    with patch.object(cr, "_chain") as walk:
        cr.answer("Would you map a dependency route " + direction + "?", ctx, ag.KEY_RE, False)
        walk.assert_called_once_with(["QA-3", "QA-8"], ctx, False, False)


def test_six_nodes_keep_authorized_endpoints_without_expanding_memory():
    q = "Trace a dependency chain from QA-1 to UX-6."
    turns = [(0, q, "UX-6", ["QA-1","QA-2","QA-3","QA-4","QA-5"])]
    follow = "Of the endpoints, which was resolved earlier?"
    scoped = conversation.authorized_references(turns, AccessContext("t", ("QA","UX")))
    assert len(scoped[0][3]) == 5
    assert ag.KEY_RE.findall(cr.followup(follow, scoped, ag.KEY_RE).upper()) == ["QA-1","UX-6"]
    revoked = conversation.authorized_references(turns, AccessContext("t", ("QA",)))
    assert "UX-6" not in str(revoked)
    assert cr.followup(follow, revoked, ag.KEY_RE) is None


def test_invalid_wait_is_not_retried():
    assert ga._short_wait(Exception("try again in 1..2s")) is None
