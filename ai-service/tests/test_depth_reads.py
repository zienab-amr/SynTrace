import pytest

from syntrace_ai.assistant import (
    answer_generator as ag, conversation, dependency_walk as walk,
    source_comparison, structured_read as sr, ticket_context as tc,
)
from syntrace_ai.graph.query_engine import AccessContext

CTX = AccessContext("t", ("P",))


@pytest.fixture
def links(monkeypatch):
    rows = {f"P-{n}": {} for n in range(7)}
    def join(src, dst):
        rows[src][dst] = {"outgoing": True}
        rows[dst][src] = {"outgoing": False}
    for n in range(5):
        join(f"P-{n}", f"P-{n+1}")
    join("P-6", "P-4")
    def read(k, ctx):
        assert ctx is CTX
        return dict(key=k, assignee="user"+k, url="https://local/"+k,
                    status_category="done" if k == "P-6" else "new")
    monkeypatch.setattr(sr, "_read", read)
    monkeypatch.setattr(sr, "_edges", lambda k, ctx: rows[k])
    return rows


@pytest.mark.parametrize("depth", [1, 2, 3, 4, 5])
def test_depth_in_both_directions(links, depth):
    origin = f"P-{5-depth}"
    for text, keys in [(f"trace a {depth}-hop blocking path from @ to @", (origin, "P-5")),
                       (f"starting at @, follow {depth} edges back to @", ("P-5", origin))]:
        spec = walk.plan(text, keys)
        result = walk.answer(spec, CTX, False)
        assert result["answer"].count(" blocks ") == depth
        assert len(result["links"]) == depth + 1
        assert result["answer"].startswith(origin + " blocks ")


def test_no_reverse_inference(links):
    result = walk.answer(("P-0","P-3",3,False), CTX, False)
    assert "No recorded" in result["answer"]


def test_scope_or_incomplete(links):
    links["P-3"] = None
    result = walk.answer(("P-5","P-1",4,False), CTX, False)
    assert result["source"] == "partial" and not result["links"]


def test_missing_inverse_edge(links):
    del links["P-2"]["P-3"]
    assert walk.answer(("P-5","P-1",4,False), CTX, False)["source"] == "partial"


def test_no_cycles(links):
    links["P-1"]["P-4"] = {"outgoing": False}
    links["P-4"]["P-1"] = {"outgoing": True}
    assert "No recorded" in walk.answer(("P-5","P-4",5,False), CTX, False)["answer"]


@pytest.mark.parametrize("q", ["trace a 6-hop path from @ to @", "trace a 2-hop path from @ to @ before noon",
                                "do not trace the 3-hop path from @ to @"])
def test_no_partial_parse(q):
    assert walk.plan(q, ("P-2","P-3")) is None


def test_filter_applies_to_intermediate_only(links):
    result = walk.answer(("P-4",None,2,True), CTX, False)
    assert "P-6" not in str(result)
    assert "P-2 blocks P-3." in result["answer"]


def test_context_subject():
    turns = [(0,"Focus on P-4. Who owns it?", "stale", ["P-0","P-4"])]
    q = conversation.standalone("Who had that ticket on 2025-01-02?", turns)
    assert "P-4" in q and "P-0" not in q and "stale" not in q
    turns = conversation.authorized_references(turns, AccessContext("t", ("Z",)))
    assert conversation._ticket_continuation("Who owns it now?", turns) is None


def test_topic_switch():
    assert conversation.standalone("Switch to P-4. Who owns this?", []) == "Who owns P-4?"
    assert conversation._explicit_subject("Switch to P-4. Who owns P-2?") is None


@pytest.mark.parametrize("comment,decision", [
    ("Service not disabled", "Service enabled"), ("Service enabled?", "Service disabled"),
    ("Vendor accepted", "Server rejected"), ("Update pending", "Update accepted")])
def test_no_unsupported_contradiction(comment, decision):
    assert "does not establish" in source_comparison.assessment(
        [dict(text=comment)], [dict(text=decision)], False)


def test_conflicting_states():
    assert "Possible discrepancy" in source_comparison.assessment(
        [dict(text="Gateway disabled")], [dict(text="Gateway enabled")], False)


def test_no_unrelated_date_query():
    assert tc.handoff_event("who got @ from Lee? what day did they take over".lower()) == ("from","lee")
    assert tc.handoff_event("who got @ from lee? what day is the launch") is None
