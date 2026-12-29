"""Role binding must survive changes in word order, evidence and scope."""
import pytest

from syntrace_ai.assistant import answer_generator as ag, dependency_constraints as dc, semantic_plan as sp
from syntrace_ai.graph.query_engine import AccessContext


@pytest.mark.parametrize("predicate,downstream", [
    ("What unresolved issues depend on @?", True),
    ("Which open tasks does @ depend on?", False),
    ("Which pending items rely upon @?", True),
    ("What open issues is @ still waiting for?", False),
    ("ايه المفتوح اللي مستني @", True),
    ("@ منتظرة ايه من المفتوح", False),
    ("What unfinished tasks cannot start without @?", True),
])
def test_subject_and_complement(monkeypatch, predicate, downstream):
    monkeypatch.setattr(dc, "execute", lambda request, *_: request)
    plan = dc.answer(predicate.replace("@", "ART-62"), AccessContext("tenant", ("ART",)), ag.KEY_RE, False)
    assert plan.state is dc.State.OPEN and plan.target == "ART-62"
    assert plan.outgoing is downstream


@pytest.mark.parametrize("question", [
    "Which unresolved tasks rely on ART-62 according to meeting notes?",
    "Which open tasks are waiting for ART-62 since yesterday?",
    "Which open items depend on ART-62 in the next sprint?",
    "Which pending obstacles are preventing ART-62 from shipping by the deadline?",
    "Which pending tasks depend on DENY-1?",
])
def test_reject_before_lookup(monkeypatch, question):
    monkeypatch.setattr(dc, "execute", lambda *_: pytest.fail("unsafe read"))
    monkeypatch.setattr(sp, "matches_role", lambda *_: pytest.fail("unexpected classification"))
    result = dc.answer(question, AccessContext("tenant", ("ART",)), ag.KEY_RE, False)
    assert result["source"] == "partial" and not result["links"]


@pytest.mark.parametrize("text", [
    "who reported it", "who approved this", "who was handling it", "who reviewed that",
    "مين كان ماسكها", "مين فتحها", "who has it according to the meeting",
])
def test_person_does_not_imply_owner(monkeypatch, text):
    monkeypatch.setattr(sp, "matches_role", lambda *_: pytest.fail("unsupported role"))
    assert not sp.owner_reference(text)


def test_views_must_not_conflict(monkeypatch):
    monkeypatch.setattr(sp, "_role_vectors", lambda: ())
    def ranks(text, _):
        return {"owner": .35, "other": .61, "obstacle": text}
    monkeypatch.setattr(sp, "_rank", ranks)
    assert sp.matches_role(.75, "obstacle", predicate=.60)
    assert not sp.matches_role(.75, "obstacle", predicate=.50)
    assert not sp.matches_role(.61, "obstacle")
    assert not sp.matches_role(float("nan"), "obstacle")


def test_missing_embedding_does_not_authorize_inference(monkeypatch):
    def offline():
        raise TimeoutError
    monkeypatch.setattr(sp, "_role_vectors", offline)
    assert not sp.matches_role("unknown", "owner")
