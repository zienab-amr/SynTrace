import pytest
from syntrace_ai.assistant import answer_generator as ag, graph_agent, graph_plan as gp
from syntrace_ai.graph import query_engine as graph

CTX = graph.AccessContext("t", ("CAT",))


@pytest.mark.parametrize("question", [
    "Who was the owner of CAT-4 on 2025-01-01 according to the meeting?",
    "Who wrote the previous comment on CAT-4?",
    "What's the latest comment by John on CAT-4?",
    "Show open blockers of CAT-4 plus priority",
    "Did the owner not leave the latest comment on CAT-4?",
    "Was CAT-4 assigned to Jo on 2025-01-01?",
    "Who owned CAT-4 at noon on 2024-10-10?",
    "Who owned CAT-4 on March 38, 2025?",
    "What was the last comment and status of CAT-4?",
    "Delete the latest comment on CAT-4",
    "مين كتب آخر تعليق على CAT-4 في الاجتماع؟",
])
def test_no_partial_answer(monkeypatch, question):
    monkeypatch.setattr(gp, "matches", lambda *_: True)
    assert gp.build(question, ag.KEY_RE) is None


def test_semantic_veto(monkeypatch):
    monkeypatch.setattr(gp, "matches", lambda *_: False)
    assert gp.build("Who left the latest comment on CAT-4?", ag.KEY_RE) is None


def test_account_evidence(monkeypatch):
    card = dict(key="CAT-4", assignee="Alex", account="private1", url="jira",
                latest=[dict(created="2024-02-10T00:00:00Z", author="Alex", account="private2")])
    monkeypatch.setattr(graph, "people_snapshot", lambda *_: card)
    walk = graph_agent.Walk(CTX, "Is CAT-4's owner the same user as the latest commenter?")
    assert not graph_agent._consistent_reply("Same Jira account.", walk)
    args = dict(key="CAT-4", operation="compare_accounts")
    result = walk.jira_people_evidence(args)
    assert "Different Jira accounts" in result and "private" not in result
    assert graph_agent._consistent_reply(result, walk)
    assert not graph_agent._consistent_reply(result + "\nSame Jira account.", walk)
    card["account"] = None
    assert "can't verify" in gp.execute(gp.Plan(gp.Op.ACCOUNT, ("CAT-4",)), CTX)["answer"]
    card["url"] = None
    assert gp.execute(gp.Plan(gp.Op.ACCOUNT, ("CAT-4",)), CTX) is None


def test_reject_wrong_scope_and_unseen_keys(monkeypatch):
    monkeypatch.setattr(graph, "people_snapshot", lambda *_: pytest.fail("unexpected read"))
    assert gp.execute(gp.Plan(gp.Op.ACCOUNT, ("HR-8",)), CTX) is None
    with pytest.raises(ValueError):
        graph_agent.Walk(CTX, "CAT-2").jira_people_evidence(dict(key="CAT-4", operation="compare_accounts"))


def test_time_boundary(monkeypatch):
    monkeypatch.setattr(gp, "matches", lambda *_: True)
    stamp = "2024-03-04T01:00:00Z"
    q = f"Compare CAT-4 owner before {stamp} and at that instant"
    plan = gp.build(q, ag.KEY_RE)
    assert plan.points == (gp.Point(stamp, True), gp.Point(stamp))
    monkeypatch.setattr(graph, "people_snapshot", lambda *_: dict(
        key="CAT-4", created="2023-01-01T00:00:00Z", assignee="Alex", url="jira"))
    monkeypatch.setattr(graph, "get_assignment_history", lambda *a, **kw: [
        {"at": stamp, "from": "Sam", "to": "Alex"}])
    first, second = gp.execute(plan, CTX)["answer"].splitlines()
    assert first.endswith("Sam") and second.endswith("Alex")
    with pytest.raises(ValueError):
        graph_agent.Walk(CTX, q).jira_people_evidence(dict(
            key="CAT-4", operation="assignment_at", date=stamp[:10]))
