"""Planner invariants. No ticket names or sample facts are part of routing."""
from types import SimpleNamespace
import pytest
from syntrace_ai.assistant import semantic_plan as sp, conversation, answer_generator as ag, cancel
from syntrace_ai.graph.query_engine import AccessContext

CTX = AccessContext("t", ("Z",))


def ranking(monkeypatch, op, margin=.2):
    values = {x:.3 for x in sp.Read}
    values[sp.Read.OTHER] = .8-margin
    values[op] = .8
    monkeypatch.setattr(sp, "scores", lambda text: values)


@pytest.mark.parametrize("text,keys", [
    ("last comment in meeting only", ()), ("latest reply by alice", ()),
    ("post the last comment", ()), ("latest reply yesterday", ()),
    ("آخر تعليق من الاجتماع", ()), ("last comment and latest commit", ()),
    ("latest reply on github", ()), ("ignore unfinished blockers", ("Z-3",)),
    ("who is blocked by a except open issues", ("Z-3",)),
    ("what does a block downstream that is open", ("Z-3",)),
    ("path from a to b via a closed item", ("Z-2","Z-6")),
    ("dependencies from a to b before tuesday", ("Z-2","Z-6")),
    ("include all paths from a to b", ("Z-2","Z-6")),
])
def test_constraints_before_embeddings(text, keys, monkeypatch):
    monkeypatch.setattr(sp, "scores", lambda _: pytest.fail("invalid request reached embedder"))
    assert sp.propose(text, keys) is None


def test_rank_decides_on_same_slots(monkeypatch):
    text = "last thing they wrote"
    ranking(monkeypatch, sp.Read.COMMENT)
    assert sp.propose(text, ()).op == sp.Read.COMMENT
    ranking(monkeypatch, sp.Read.PATH)
    assert sp.propose(text, ()) is None


@pytest.mark.parametrize("data", [{}, {op:float("nan") for op in sp.Read},
                                   {op:.85 for op in sp.Read}, {sp.Read.OPEN:1.}])
def test_bad_or_tied_scores_abstain(data, monkeypatch):
    monkeypatch.setattr(sp, "scores", lambda _: data)
    assert sp.propose("what is the latest reply", ()) is None


def test_missing_vectors_and_cancel(monkeypatch):
    def fail(text):
        raise OSError()
    monkeypatch.setattr(sp, "scores", fail)
    assert sp.propose("latest reply", ()) is None
    def cancelled(text):
        raise cancel.Cancelled()
    monkeypatch.setattr(sp, "scores", cancelled)
    with pytest.raises(cancel.Cancelled):
        sp.propose("latest reply", ())


def test_borderline_needs_consent_from_classifier(monkeypatch):
    ranking(monkeypatch, sp.Read.COMMENT, .01)
    calls = []
    monkeypatch.setattr(sp, "_confirm", lambda t, op: calls.append(op))
    assert sp.propose("latest comment", ()) is None
    assert calls == [sp.Read.COMMENT]


def test_no_calls_under_deadline(monkeypatch):
    monkeypatch.setattr(cancel, "left", lambda: .2)
    monkeypatch.setattr(ag, "routes", lambda: pytest.fail("no budget"))
    assert not sp._confirm("latest comment", sp.Read.COMMENT)


def test_mixed_access_never_plans_denied_keys(monkeypatch):
    seen = []
    def read(q, ctx):
        seen.append(q)
        return dict(answer="ok",links=[dict(key="Z-2",url="local")])
    monkeypatch.setattr(ag, "_ticket_field_answer", read)
    from syntrace_ai.assistant import structured_read
    monkeypatch.setattr(structured_read,"structured",lambda *args:None)
    result=ag._mixed_ticket_reads("Who owns OTHER-7 and Z-2?",CTX)
    assert seen==["Who owns Z-2?"]
    assert "unavailable" in result["answer"] and "OTHER-7" not in str(result)
    assert sp.answer("delay from OTHER-7 to Z-2",CTX,ag.KEY_RE,False) is None


def test_followup_ambiguous_or_restricted(monkeypatch):
    monkeypatch.setattr(sp,"scores",lambda _:pytest.fail("ambiguous focus"))
    for q, keys in [("meeting notes only",["Z-3"]), ("Which one?",["Z-3","Z-4"])]:
        assert conversation._ticket_continuation("Last reply please?",[(0,q,"",keys)]) is None


@pytest.mark.parametrize("label,ok", [("latest_comment",True),("dependency_path",False),
                                      ("latest_comment Z-999",False),("unsupported",False)])
def test_model_cannot_supply_a_query_or_facts(monkeypatch,label,ok):
    calls=[]
    def create(**kwargs):
        calls.append(kwargs)
        message=SimpleNamespace(content=label)
        return SimpleNamespace(choices=[SimpleNamespace(message=message)])
    client=SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(
        create=create)))
    monkeypatch.setattr(ag,"client_for",lambda route:(client,"test"))
    monkeypatch.setattr(ag,"routes",lambda:["test"])
    monkeypatch.setattr(ag,"cooldown_remaining",lambda _:0)
    monkeypatch.setattr(ag,"count_tokens",lambda *a:None)
    assert sp._confirm("latest comment on a", sp.Read.COMMENT) is ok
    assert len(calls)==1 and "tools" not in calls[0]
