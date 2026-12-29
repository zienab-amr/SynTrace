"""Authorization and evidence contracts independent of particular evaluation graphs."""
from types import SimpleNamespace
import pytest

from syntrace_ai.assistant import answer_generator as ag, decision_read as decisions
from syntrace_ai.assistant import graph_agent, meeting_only, source_comparison as comp
from syntrace_ai.graph.query_engine import AccessContext


@pytest.mark.parametrize("question,scope", [
    ("في الاجتماع الرسمي بس مين المسؤول؟", {"meeting"}),
    ("From the approved meeting notes only", {"meeting"}),
    ("Exclusively from Jira", {"jira"}),
    ("only use GitHub", {"github"}),
    ("Compare Jira to the meeting", set()),
])
def test_ceiling(question, scope):
    assert meeting_only.sources(question) == scope


def test_jira_only():
    ctx = AccessContext("example", ("A",), meeting_projects=("B",), allowed_github_binding_ids=("b",))
    scoped = meeting_only.restrict(ctx, "jira")
    assert scoped.allowed_projects == ("A",) and not scoped.can_read_meetings
    assert not scoped.allowed_github_binding_ids and not scoped.can_read_github_activity


@pytest.mark.parametrize("text", ["Download limit 30 MB", "Upload limit 3 GB", "Upload limit 4 Mb",
                                  "Upload limit 10 MB or 20 MB", "Not an upload limit of 20 MB",
                                  "Previous upload limit 50 MB", "Upload limit 3 MB per day"])
def test_ambiguous_values(text):
    assert comp.difference(text, "Upload limit 1 MB per month") is None


def test_decimal():
    assert "1.35 EUR" in comp.numeric_text(comp.difference("Transfer EUR 3.45", "Transfer 2.10 EUR"), False)


def test_grounded_choice(monkeypatch):
    record = {"ONE-2": {"comment": "Testing is pending. QA will review."}}
    for reply in ('{"key":"ONE-1","quote":"Testing is pending."}', '{"key":"ONE-2","quote":"Testing is"}'):
        monkeypatch.setattr(ag, "_complete", lambda *a, **kw: reply)
        assert decisions._prioritize("why", record, ["ONE-2"]) is None
    monkeypatch.setattr(ag, "_complete", lambda *a, **kw: '{"key":"ONE-2","quote":"Testing is pending."}')
    assert decisions._prioritize("why", record, ["ONE-2"]) == ("ONE-2", "Testing is pending.")


def test_partial():
    result = dict(status="ok", answer="Wait for DAL-13.")
    assert decisions.check_coverage("Should we ship DAL-13 and DAL-41?", result, ag.KEY_RE, False)["source"] == "partial"


def test_scope_and_missing_commit(monkeypatch):
    ctx = AccessContext("example", ("A",), github_projects=("S",), allowed_github_binding_ids=("b",),
                        github_jira_project_bindings=(("b", "S", "A"),))
    calls = []

    def read(scope, *args, **kwargs):
        calls.append(scope.allowed_github_binding_ids)
        return dict(pull_requests=[dict(repo="r", number=7, state="open")], commits=[dict(sha=None)])
    monkeypatch.setattr(decisions.github_graph, "activity", read)
    assert decisions._delivery("B-1", ctx, False)["source"] == "partial"
    assert "PR #7" in decisions._delivery("A-1", ctx, False)["answer"]
    assert calls == [("b",)]


def test_reads():
    walk = SimpleNamespace(read=0, urls={"GO-2": "x", "GO-3": "y"})

    def query(call):
        walk.read += 1
        return "result"
    walk.run = query
    cache = {}

    def reused(args):
        call = SimpleNamespace(function=SimpleNamespace(name="get_links", arguments=args))
        return graph_agent._read_once(walk, call, cache)[1]
    assert not reused('{"key":"GO-2","limit":2}')
    assert reused('{"limit":2, "key":"GO-2"}')
    assert not reused('{"key":"GO-3","limit":2}')
    assert not reused('{"key":"GO-2","limit":5}')
    assert not reused('{"key":"GO-4"}')
    assert not reused('{"key":"GO-4"}')
