"""Composition and scope tests for multilingual directed relation reads."""
import pytest

from syntrace_ai.assistant import answer_generator as ag, dependency_constraints as dc, relation_language as lang
from syntrace_ai.graph.query_engine import AccessContext


@pytest.mark.parametrize("q,depth", [
    ("Show the prerequisites of the blockers of @", 2),
    ("مين موقف اللي معطل اللي موقف @", 3),
    ("what blocks the blockers of the blockers of the blockers of @", 4),
    ("eh elly me3atal el blockers of @", 2),
])
def test_composition_not_fixed_depth(q, depth):
    assert lang.nested(dc.normalize(q)) == lang.Chain(depth, False, False)


def test_filter_scope():
    assert lang.nested("what blocks the open blockers of @") == lang.Chain(2, True, False)
    assert lang.nested("what blocks the blockers of @? skip done at each hop") == lang.Chain(2, False, True)
    assert not lang.nested("what blocks the blockers of @ except completed")
    assert not lang.nested("which active blockers of the closed blockers of @")


@pytest.mark.parametrize("modifier", [
    "from the meeting transcript", "on the previous sprint", "in the last 12 days",
    "owned by Rania", "unless urgent", "via github", "excluding completed tasks by Jen",
])
def test_never_drop_extra_constraints(monkeypatch, modifier):
    monkeypatch.setattr(dc.dependency_walk, "answer", lambda *a, **kw: pytest.fail("unsafe traversal"))
    result = dc.answer("Which blockers of the blockers of TZ-4 " + modifier,
                       AccessContext("r", ("TZ",)), ag.KEY_RE, False)
    assert result["source"] == "partial" and not result["links"]


def test_unauthorized_nested_read(monkeypatch):
    monkeypatch.setattr(dc.dependency_walk, "answer", lambda *a, **kw: pytest.fail("unsafe traversal"))
    result = dc.answer("What blocks the blockers of NM-43?", AccessContext("r", ("TZ",)), ag.KEY_RE, False)
    assert result["source"] == "partial" and not result["links"]


def test_only_derive_referents_from_complete_scoped_paths():
    lines = ["BX-1 blocks BX-2.", "BX-2 blocks BX-3.", "BX-1 · Assignee: Kim", "BX-2 · Assignee: Ho"]
    def read(rows, projects=("BX",)):
        return lang.endpoints(rows, "BX-3", 2, projects, ag.KEY_RE)
    assert read(lines) == ("BX-1",)
    assert read(lines[:-1]) == ()
    assert read(lines, ()) == ()
    assert read(["BX-2 blocks BX-1."] + lines[1:]) == ()
    assert set(read(["BX-4 blocks BX-2."] + lines + ["BX-4 · Assignee: Lu"])) == {"BX-1", "BX-4"}


@pytest.mark.parametrize("phrase", ["who was the first owner", "who owned it last week",
                                    "مين ماسكها امبارح", "meen approved it", "original reporter"])
def test_no_invented_current_ownership(phrase):
    assert lang.owner_slot(dc.normalize(phrase)) is None


def test_keep_numeric_conditions():
    assert "12" in dc.normalize("meen me3atal @ in 12 days")
    assert dc.normalize("el ma2fool") == "the closed"


@pytest.mark.parametrize("verb", ["استبعد", "واستبعد", "تستبعد", "هنستبعد"])
def test_exclusion_is_not_a_date(verb):
    assert not dc._EXTRA.search(dc.normalize(verb + " المنتهي"))


@pytest.mark.parametrize("phrase", ["بعد يومين", "وقبل التسليم", "وبعدها", "قبلها", "لبعد بكرة"])
def test_temporal_qualifiers_are_still_guarded(phrase):
    assert dc._EXTRA.search(dc.normalize(phrase))
