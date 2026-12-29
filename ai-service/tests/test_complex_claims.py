"""Scoped graph answers, approval evidence and conversation routing. No network."""
from unittest.mock import patch

import pytest

from syntrace_ai.assistant import conversation, cross_source, graph_agent as agent
from syntrace_ai.graph.query_engine import AccessContext


def walk(question="What happened to OPS-7?"):
    run = agent.Walk(AccessContext("test", ("OPS",)), question)
    run._saw("OPS-7", record={"status": "Open", "assignee": "Salma"})
    run._saw("OPS-9", record={"status": "Closed", "assignee": "Hana"})
    return run


@pytest.mark.parametrize("reply,valid", [
    ("OPS-7 اتقفلت خلاص.", False), ("OPS-9 اتقفلت.", True),
    ("OPS-7 et2aflet.", False), ("OPS-9 et2afalet.", True),
    ("OPS-7 was deployed to production yesterday.", False),
    ("I cannot verify deployment for OPS-7.", True),
    ("OPS-9 was delayed by 3 weeks.", False),
    ("Salma authored the commit for OPS-7.", False),
    ("The PM approved OPS-7 in a meeting.", False),
    ("OPS-7 was merged in PR #987.", False),
    ("Hana has closed OPS-9.", False),
])
def test_claim_checks(reply, valid):
    run = walk()
    assert agent._consistent_reply(reply, run) is valid
    assert bool(agent._checked(reply, run)) is valid


@pytest.mark.parametrize("name,valid", [("Salma", True), ("Hana", False), ("No evidence.", True)])
def test_short_answer_uses_requested_ticket(name, valid):
    assert agent._consistent_reply(name, walk("Who owns OPS-7?")) is valid


def test_history_not_assignee_supports_closure():
    run = walk()
    change = dict(at="today", field="status", to="Closed", by="Salma")
    change["from"] = "Open"
    with patch.object(agent, "get_workitem_card", return_value={"status": "Closed"}), \
            patch.object(agent, "get_change_history", return_value=[change]):
        run.get_history({"key": "OPS-9"})
    assert agent._checked("Salma closed OPS-9.", run)
    assert not agent._checked("Hana closed OPS-9.", run)


@pytest.mark.parametrize("outgoing", [True, False])
def test_actual_link_direction(outgoing):
    run = walk()
    source, target = ("OPS-7", "OPS-9") if outgoing else ("OPS-9", "OPS-7")
    with patch.object(agent, "get_workitem_card", return_value={"url": "https://example.invalid/OPS-7"}), \
            patch.object(agent, "get_all_relations", return_value=[
        dict(key="OPS-9", relation="BLOCKS", outgoing=outgoing, summary="Build", status="Closed")
    ]):
        run.get_links({"key": "OPS-7"})
    assert run.urls["OPS-7"].endswith("OPS-7")
    assert agent._checked(f"{source} blocks {target}.", run)
    assert not agent._checked(f"{source} is blocked by {target}.", run)
    assert not agent._checked(f"{target} blocks {source}.", run)


def test_project_followup_preserves_release_question():
    question = "Did the latest meeting requirements ship?"
    turns = conversation.from_history([(question, cross_source.project_prompt(question))])
    rewritten = conversation.standalone("OPS", turns, complete=lambda *a, **kw: None)
    assert cross_source.meeting_intent(rewritten) == ("delivery", "OPS")
    assert cross_source.meeting_intent("el requirements bta3et a5er meeting etnafzet?") == ("implementation", None)


@pytest.mark.parametrize("previous,key", [("OPS-7", "OPS-7"), ("OPS-7 OPS-9", ""), ("HID-2", "")])
def test_followup_requires_one_authorized_ticket(previous, key):
    turns = conversation.authorized_references(
        conversation.from_history([(previous, previous)]), walk().ctx)
    reply = conversation.standalone("meen el mas2ool 3anha?", turns, complete=lambda *a, **kw: None)
    assert agent.ag.KEY_RE.findall(reply.upper()) == ([key] if key else [])


def test_unverified_github_does_not_imply_absence():
    answer = agent._no_github_answer("Was it merged?")
    assert answer["status"] == "no_results"
    assert "couldn't verify" in answer["answer"]


def test_ready_fallback_precedes_wait_when_retry_header_missing(monkeypatch):
    from types import SimpleNamespace
    from unittest.mock import Mock

    class RateLimitError(Exception):
        status_code = 429

    primary, backup = Mock(), Mock()
    primary.chat.completions.create.side_effect = RateLimitError("try again in 4s")
    message = SimpleNamespace(content="Verified", tool_calls=[])
    backup.chat.completions.create.return_value = SimpleNamespace(
        choices=[SimpleNamespace(message=message)])
    monkeypatch.setattr(agent.ag, "routes", lambda: ["first", "second"])
    monkeypatch.setattr(agent.ag, "client_for",
                        lambda route: (primary if route == "first" else backup, route))
    monkeypatch.setattr(agent.ag, "cooldown_remaining", lambda route: 0)
    monkeypatch.setattr(agent.ag, "count_tokens", lambda *args: None)
    with patch.object(agent, "_short_wait", side_effect=AssertionError("unexpected wait")):
        assert agent._ask([{"role": "user", "content": "status?"}], True) is message
    primary.chat.completions.create.assert_called_once()
    backup.chat.completions.create.assert_called_once()
