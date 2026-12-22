"""Boundary tests for scoped comment, account and assignment reads."""
import re
import pytest
from syntrace_ai.assistant import people_read, structured_read
from syntrace_ai.graph import query_engine as graph

CTX = graph.AccessContext("tenant", ("UI",))
KEY = re.compile(r"\b[A-Z]+-\d+\b")


@pytest.fixture
def fixture(monkeypatch):
    card = dict(key="UI-9", assignee="Morgan", account="internal-1", url="url",
                created="2024-03-01T08:00:00Z",
                latest=[dict(created="2024-03-19T10:00:00Z", author="Morgan",
                             account="internal-2", text="Ready for review")])
    changes = [
        {"at": "2024-03-20T14:30:00Z", "from": "June", "to": "Morgan"},
        {"at": "2024-03-08T12:00:00Z", "from": "Jordan", "to": "June"},
    ]
    monkeypatch.setattr(graph, "people_snapshot", lambda k, ctx: card)
    monkeypatch.setattr(graph, "get_assignment_history", lambda k, ctx, limit: changes)
    return card, changes


def ask(q):
    return structured_read.structured(q, CTX, KEY, False)


@pytest.mark.parametrize("stamp,expected", [
    ("at 2024-03-20T14:29:59Z", "June"),
    ("at 2024-03-20T16:30:00+02:00", "Morgan"),
    ("before 2024-03-20T14:30:00Z", "June"),
    ("on 2024-03-05", "Jordan"),
    ("on 2024-03-20", "specify a time"),
    ("as of 2024-03-21", "Morgan"),
    ("on 2024-02-31", "can't verify"),
    ("on 2024-02-28", "can't verify"),
    ("on 2999-03-12", "can't verify"),
])
def test_time_boundaries(fixture, stamp, expected):
    result = ask(f"Who owned UI-9 {stamp}?")
    assert expected in result["answer"]
    assert result["links"] == [{"key": "UI-9", "url": "url"}]


@pytest.mark.parametrize("failure", ["missing", "tied", "broken", "truncated", "stale"])
def test_no_inference_from_unreliable_history(fixture, failure):
    card, rows = fixture
    if failure == "missing":
        rows.clear()
    elif failure == "tied":
        rows[1]["at"] = rows[0]["at"]
    elif failure == "broken":
        rows[1]["to"] = "Other"
    elif failure == "truncated":
        rows.extend(rows * 51)
    else:
        card["assignee"] = "Other"
    assert "can't verify" in ask("Who handled UI-9 on 2024-03-09?")["answer"]


def test_duplicate_names_are_not_identity(fixture):
    card, _ = fixture
    q = "Is the owner of UI-9 also the last commenter?"
    assert "Different Jira accounts" in ask(q)["answer"]
    card["latest"][0].update(account="internal-1", author="Renamed")
    result = ask(q)["answer"]
    assert "Same Jira account" in result and "internal-" not in result
    card["latest"][0]["account"] = None
    assert "can't verify" in ask(q)["answer"]


def test_repeated_handoff_needs_clarification(fixture):
    _, rows = fixture
    rows.append({"at": "2024-03-04T12:00:00Z", "from": "June", "to": "Jordan"})
    assert "can't verify" in ask("Who inherited UI-9 from June?")["answer"]


def test_tied_comment_times(fixture):
    card, _ = fixture
    card["latest"].append(dict(card["latest"][0], author="Other"))
    assert "can't determine" in ask("Who left the latest comment on UI-9?")["answer"]


@pytest.mark.parametrize("q", [
    "Who did not write the last comment on UI-9?",
    "Who was assigned to UI-9 last year and why?",
    "Who commented last on UI-9 before the release?",
    "Who owns UI-9 and SEC-2?",
    "Are UI-9 and UI-9 assigned to the same person?",
    "Who posted the latest comment on UI-9 according to the meeting?",
])
def test_do_not_drop_constraints(q, monkeypatch):
    monkeypatch.setattr(graph, "people_snapshot", lambda *a: pytest.fail("unexpected read"))
    assert ask(q) is None
