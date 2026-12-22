"""Guard against inferring a path solely from a pair of keys or a topic."""
import pytest

from syntrace_ai.assistant import conversation, dependency_walk as walk, structured_read, ticket_context
from syntrace_ai.graph.query_engine import AccessContext


@pytest.mark.parametrize("modifier", ["without blocked tickets", "unless closed", "before Friday",
                                     "and delete them", "except bugs", "via the ticket", "from the meeting"])
def test_unrepresented_path_constraints(modifier):
    assert walk.plan("map a blocking path from @ to @ " + modifier, ("A-1", "A-2")) is None


@pytest.mark.parametrize("q", ["skip open blockers of @", "show finished blockers of @",
                               "what is blocking @ except open issues", "show unresolved blockers of @ before may",
                               "which open tickets does @ block"])
def test_not_an_open_incoming_query(q):
    assert walk.plan(q, ["A-1"]) is None


def test_direction_and_length():
    assert walk.plan("map the dependency route from @ back to @", ["A-8", "A-4"]) == ("A-8","A-4",None,False)
    assert walk.plan("outline the three-step route from @ to @ using blocks", ["A-8","A-4"]) == ("A-4","A-8",3,False)


def test_recompute_shortest_path(monkeypatch):
    rows = {k:{} for k in ("T-3","T-8","T-1")}
    def join(x,y):
        rows[x][y] = {"outgoing": True}
        rows[y][x] = {"outgoing": False}
    join("T-3","T-8")
    join("T-8","T-1")
    monkeypatch.setattr(structured_read, "_edges", lambda key,ctx: rows[key])
    monkeypatch.setattr(structured_read, "_read", lambda key,ctx: dict(key=key,assignee="X",url="u"))
    spec = walk.plan("find the blocking chain from @ to @", ["T-3","T-1"])
    def answer():
        return walk.answer(spec, AccessContext("t",("T",)),False)["answer"]
    assert "T-8" in answer()
    join("T-3","T-1")
    assert "T-8" not in answer()
    rows["T-1"] = None
    assert "can't verify" in answer()


@pytest.mark.parametrize("day", ["29 February 2024", "february 29, 2024", "٢٩ فبراير ٢٠٢٤"])
def test_leap_day(day):
    assert ticket_context._normalize(day.lower()) == "2024-02-29"


def test_fragment_requires_unambiguous_scope():
    for question,keys in [("Show both",["A-1","A-2"]), ("From meetings only",["A-1"])]:
        turns = [(0,question,"",keys)]
        assert conversation._ticket_continuation("The owner on May 2, 2025?",turns) is None
    turns = [(0,"Who owns A-1?", "", ["A-1"])]
    assert conversation._ticket_continuation("The owner on February 29, 2025?",turns) is None
