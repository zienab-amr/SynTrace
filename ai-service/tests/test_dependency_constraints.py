from types import SimpleNamespace

import pytest
from syntrace_ai.assistant import (
    answer_generator as ag, cancel, dependency_constraints as dc,
    dependency_walk as walk, structured_read as sr,
)

CTX = SimpleNamespace(allowed_projects=("T",))


@pytest.mark.parametrize("phrase,expected", [
    ("بلاش المقفول", dc.State.OPEN),
    ("مش عايز اللي خلص", dc.State.OPEN),
    ("متجيبش المنتهي", dc.State.OPEN),
    ("من غير المفتوح", dc.State.DONE),
    ("closed ones only", dc.State.DONE),
    ("excluding resolved", dc.State.OPEN),
    ("ignore open tasks", dc.State.DONE),
    ("include completed ones too", dc.State.ANY),
    ("open only. skip finished", dc.State.OPEN),
    ("open only, exclude unfinished", None),
    ("ignore closed. ignore open", None),
    ("do not exclude closed", None),
    ("استبعد شغل الفريق", None),
])
def test_polarity(phrase, expected):
    assert dc._state(phrase) is expected


@pytest.mark.parametrize("phrase,expected", [
    ("if @ falls behind, could @ feel the impact", ("T-2", "T-3")),
    ("would @ be impacted by @", ("T-3", "T-2")),
    ("is @ downstream of @", ("T-3", "T-2")),
    ("هل @ هتتاثر لو @ اتاخرت", ("T-3", "T-2")),
    ("@ or @, what is the impact", None),
])
def test_roles(phrase, expected):
    assert dc._roles(phrase, ("T-2", "T-3")) == expected


@pytest.mark.parametrize("q", [
    "What prerequisites are holding up T-3? Skip done items.",
    "مين موقف T-3؟ من غير المقفول",
    "Could a setback on T-1 affect T-3?",
    "Does T-2 indirectly affect T-4?",
])
def test_unavailable_graph_never_degrades_to_cards(monkeypatch, q):
    def offline(*args, **kw):
        raise TimeoutError
    monkeypatch.setattr(sr, "_read", offline)
    monkeypatch.setattr(ag, "answer_key_question", lambda *args: pytest.fail("unscoped fallback"))
    result = ag.generate_answer_result(q, CTX)
    assert result["source"] == "partial" and not result["links"]


def test_cancel_is_not_a_graph_miss(monkeypatch):
    def stop():
        raise cancel.Cancelled()
    monkeypatch.setattr(cancel, "check", stop)
    with pytest.raises(cancel.Cancelled):
        dc.answer("Can T-1 affect T-2?", CTX, ag.KEY_RE, False)


def test_direct_and_indirect_paths_coexist(monkeypatch):
    rows={k:{} for k in ["T-1","T-2","T-3"]}
    for a,b in [("T-1","T-2"),("T-2","T-3"),("T-1","T-3")]:
        rows[a][b]={"outgoing":True}
        rows[b][a]={"outgoing":False}
    monkeypatch.setattr(sr,"_edges",lambda k,ctx:rows[k])
    closed=set()
    def read(k,ctx):
        return dict(key=k,assignee="Sam",url=k,status_category="done" if k in closed else "new")
    monkeypatch.setattr(sr,"_read",read)
    def ask(text):
        return dc.answer(text,CTX,ag.KEY_RE,False)
    assert "T-2" in ask("Can T-1 indirectly affect T-3?")["answer"]
    assert "T-2" not in ask("Can T-1 directly affect T-3?")["answer"]
    closed.add("T-2")
    restricted=ask("Can T-1 indirectly affect T-3? Exclude closed tickets.")
    assert "T-2" not in str(restricted) and "No recorded indirect" in restricted["answer"]
    rows["T-3"]=None
    assert ask("Does T-1 impact T-3?")["source"]=="partial"


def test_unknown_state_never_means_open(monkeypatch):
    monkeypatch.setattr(sr,"_read",lambda k,ctx:dict(key=k,status="Custom",assignee="R",url=k))
    monkeypatch.setattr(sr.graph,"get_all_relations",lambda *_:[
        dict(key="T-8",status="Custom",assignee="R",relation="BLOCKS",outgoing=False,url="u")])
    r=dc.answer("Which open blockers for T-1?",CTX,ag.KEY_RE,False)
    assert r["source"]=="partial" and "T-8" not in str(r)
