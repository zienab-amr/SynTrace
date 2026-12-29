"""Budget, compound intent, scoped evidence and directed path regressions."""
from types import SimpleNamespace as NS

import pytest

from syntrace_ai.assistant import answer_generator as ag, cancel, graph_agent as ga, structured_read as read
from syntrace_ai.graph import query_engine as graph

CTX = graph.AccessContext("demo", ("OPS", "WEB"))


@pytest.mark.parametrize("detail", [
    "Name the author.", "Include the comment author.", "Show the dependency chain.",
    "Exclude resolved tasks.", "عايزة اسم المسؤول ورقم التذكرة.",
])
def test_ticket_qualifiers_are_not_independent_questions(detail):
    first = "What blocks WEB-20?"
    question = f"{first} {detail}"
    assert ag._ticket_question_parts(question) == [question]
    assert ag._ticket_question_parts(first + " What is the current sprint?") == [
        first, "What is the current sprint?"]


def card(key, ctx):
    assert ctx is CTX
    return dict(key=key, status="Open", status_category="new", project=key.split("-")[0],
                assignee="Laila", url="https://example.invalid/" + key)


def call(name, key):
    fn = NS(name=name, arguments='{"key":"' + key + '"}')
    return NS(content="", tool_calls=[NS(function=fn, id="1")])


@pytest.mark.parametrize("remaining,terminal", [(24, False), (10, True), (3, True)])
def test_time_left_after_a_tool(monkeypatch, remaining, terminal):
    monkeypatch.setattr(ga, "_seconds_left", lambda: remaining)
    flags = []
    def ask(messages, final):
        flags.append(final)
        return call("get_ticket", "WEB-20") if len(flags) == 1 else None
    monkeypatch.setattr(ga, "_ask", ask)
    monkeypatch.setattr(ga.Walk, "run", lambda self, tool: "observed")
    ga.answer("Check WEB-20", CTX)
    assert flags == [False, terminal]


@pytest.mark.parametrize("visible", [True, False])
def test_late_limit_preserves_only_scoped_observations(monkeypatch, visible):
    replies = [call("get_comments", "WEB-20"), None]
    monkeypatch.setattr(ga, "get_workitem_card", card)
    monkeypatch.setattr(ga, "find_comments", lambda *a, **kw: [
        dict(created="2026-01-01", text="Check rollout", author="Salma")])
    monkeypatch.setattr(ga, "ticket_lines", lambda keys, ctx: [card(keys[0], ctx)] if visible else [])
    def ask(*args):
        if len(replies) == 1:
            cancel.mark_limited()
        return replies.pop(0)
    monkeypatch.setattr(ga, "_ask", ask)
    tok = cancel.start("test-limit", 30)
    try:
        r = ga.answer("Review WEB-20 comments", CTX)
        if visible:
            assert r["source"] == "partial"
            assert "Check rollout" in r["answer"] and "Salma" in r["answer"]
            assert [v["key"] for v in r["links"]] == ["WEB-20"]
        else:
            assert r is None
    finally:
        cancel.finish(tok)
    assert not cancel.provider_limited()


@pytest.mark.parametrize("issue", ["valid", "restricted", "truncated", "duplicate", "missing_reverse"])
def test_two_hops_require_consistent_scoped_edges(monkeypatch, issue):
    def edge(key, out):
        return dict(card(key, CTX), outgoing=out, relation="BLOCKS")
    def links(key, ctx):
        if key == "WEB-20":
            return [edge("WEB-5", False)]
        rows = [edge("OPS-9", False), edge("WEB-20", True)]
        if issue == "restricted":
            rows[0]["restricted"] = True
        if issue == "truncated":
            return rows * graph.MAX_RESULTS
        if issue == "duplicate":
            rows.append(rows[0])
        if issue == "missing_reverse":
            rows.pop()
        return rows
    monkeypatch.setattr(graph, "get_workitem_card", card)
    monkeypatch.setattr(graph, "get_all_relations", links)
    r = read.structured("What blocks a blocker of WEB-20?", CTX, ag.KEY_RE, False)
    if issue == "valid":
        assert "OPS-9 blocks WEB-5" in r["answer"] and "WEB-5 blocks WEB-20" in r["answer"]
        assert {v["key"] for v in r["links"]} == {"OPS-9", "WEB-5", "WEB-20"}
    else:
        assert r is None


@pytest.mark.parametrize("q", [
    "Who owns WEB-20 and what is its latest comment before Monday?",
    "What blocks a blocker of WEB-20 except OPS-7?",
    "Which tickets do not block a blocker of WEB-20?",
    "Does WEB-20 block OPS-7 because of last week's release?",
    "Trace the path from WEB-20 to SEC-20 via BLOCKS",
])
def test_no_guessing_for_unhandled_constraints(q):
    assert read.structured(q, CTX, ag.KEY_RE, False) is None
