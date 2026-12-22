from dataclasses import replace

import pytest

from syntrace_ai.assistant import answer_generator as ag, graph_agent, ticket_context
from syntrace_ai.graph import query_engine as graph
from syntrace_ai.meetings import meeting_notes

CTX = graph.AccessContext("tenant", ("APP",), meeting_projects=("APP",))


@pytest.fixture
def scoped(monkeypatch):
    card = dict(key="APP-42", created="2024-01-01T00:00:00Z", url="jira", assignee="Dia",
                latest=[dict(created="2024-04-04T00:00:00Z", author="Kai", text="Done")])
    rows = [{"at": "2024-03-20T11:00:00Z", "from": "Kai", "to": "Dia"},
            {"at": "2024-02-21T09:00:00Z", "from": "Lee", "to": "Kai"}]
    monkeypatch.setattr(graph, "people_snapshot", lambda k, ctx: card)
    monkeypatch.setattr(graph, "get_assignment_history", lambda *a, **kw: rows)
    return rows


@pytest.mark.parametrize("q", [
    "Who replaced Kai on APP-42? When did this happen?",
    "Who handed APP-42 over to Dia? Give me the time.",
    "Who inherited APP-42 from Kai, and when?",
])
def test_single_event(scoped, q):
    text = ag.generate_answer_result(q, CTX)["answer"]
    assert "Kai" in text and "Dia" in text and "2024-03-20T11:00:00Z" in text


def test_multiple_matches(scoped):
    scoped.append(dict(scoped[-1], **{"from": "Kai", "at": "2024-02-10T10:00:00Z"}))
    assert "can't verify" in ag.generate_answer_result("Who replaced Kai on APP-42?", CTX)["answer"]


def test_both_periods(scoped):
    text = ag.generate_answer_result("Who owned APP-42 on 2024-03-01? Who owns it now?", CTX)["answer"]
    assert "Kai" in text and "Dia" in text


def test_before_and_at(scoped):
    text = ag.generate_answer_result(
        "Who held APP-42 just before 2024-03-20T13:00:00+02:00 and at that moment?", CTX)["answer"]
    assert text.splitlines()[0].endswith("Kai") and text.splitlines()[1].endswith("Dia")


@pytest.mark.parametrize("q", [
    "who replaced kai on @ last week", "who replaced kai on @? when is the next sprint",
    "who took over @ from lee after release", "who owned @ on 2024-02-21 and why",
    "who owned @ in the meeting", "who owned @ on 2024-03-02 according to github",
])
def test_no_partial_read(monkeypatch, q):
    monkeypatch.setattr(graph, "people_snapshot", lambda *a: pytest.fail("unexpected lookup"))
    assert ticket_context.answer(q, "APP-42", CTX, False) is None


@pytest.mark.parametrize("q", [
    "Only use the transcript to tell me who owns APP-42.",
    "From meeting notes only, who owns APP-42?",
    "Based solely on the meeting, what changed?",
    "الاجتماعات بس، مين ماسك APP-42؟",
    "men el meeting bs meen masek APP-42?",
])
def test_no_source_escape(q, monkeypatch):
    monkeypatch.setattr(graph, "people_snapshot", lambda *a: pytest.fail("Jira read"))
    monkeypatch.setattr(ag, "_get_client", lambda: pytest.fail("model call"))
    def unavailable(*args, **kwargs):
        raise TimeoutError
    monkeypatch.setattr(meeting_notes, "search_meetings", unavailable)
    assert ag.generate_answer_result(q, CTX)["status"] == "search_unavailable"
    assert ag.generate_answer_result(q, replace(CTX, can_read_meetings=False))["status"] == "no_results"


def test_no_source_filter_for_ordinary_comparison():
    from syntrace_ai.assistant import meeting_only
    assert meeting_only.answer("Compare APP-42 with the meeting notes", CTX, ag.KEY_RE, False) is None


def test_full_context_for_mixed_sources():
    assert graph_agent._system_for("Compare APP-42 comments with GitHub commits") == graph_agent.SYSTEM
    assert graph_agent._system_for("Who owns APP-42 and APP-43?") == graph_agent.SYSTEM
    short = graph_agent._system_for("What is the assignment history of APP-42?")
    assert len(short) < len(graph_agent.SYSTEM) and graph_agent.EVIDENCE_RULES in short


def test_whole_history_in_order(scoped):
    text = ag.generate_answer_result("Show the ownership timeline for APP-42 with dates", CTX)["answer"]
    assert text.index("Lee → Kai") < text.index("Kai → Dia")
    assert "2024-03-20T11:00:00Z" in text
    scoped[-1]["to"] = "Sam"
    assert "gap" in ag.generate_answer_result("List assignment changes on APP-42", CTX)["answer"]


def test_no_cherry_picking_in_timeline(scoped):
    assert ticket_context.answer("list assignment history of @ since june", "APP-42", CTX, False) is None
    scoped[-1]["at"] = scoped[0]["at"]
    assert ticket_context.answer("show assignment history of @", "APP-42", CTX, False) is None
