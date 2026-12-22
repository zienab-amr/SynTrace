import pytest
from syntrace_ai.assistant import answer_generator as ag, evidence_relevance as er, dependency_constraints as dc


@pytest.mark.parametrize("question,excerpt,ok", [
    ("Which issues block XZ-6?", "XZ-6 blocks QA-2.",False),
    ("Which issues block XZ-6?", "QA-2 blocks XZ-6.",True),
    ("Which issues block XZ-6?", "XZ-6 is blocked by QA-2.",True),
    ("Which issues block XZ-6?", "XZ-6 is not blocked by QA-2.",False),
    ("Which issues block XZ-6?", "XZ-6 has a deadline.",False),
    ("What does XZ-6 block?", "XZ-6 blocks QA-2.",True),
    ("Who owns XZ-6?", "XZ-6 was mentioned. Pat owns QA-2.",False),
    ("Who owns XZ-6?", "Pat owns XZ-6.",True),
    ("Who owns XZ-6?", "Maybe Pat owns XZ-6.",False),
    ("Who owns XZ-6?", "Who owns XZ-6?",False),
    ("What was approved for XZ-6?", "XZ-6 is blocked by QA-2.",False),
    ("What was approved for XZ-6?", "We approved the rollout of XZ-6.",True),
    ("What open issues block XZ-6?", "QA-2 blocks XZ-6.",False),
])
def test_support(question,excerpt,ok):
    assert bool(er.relevant(question,excerpt,ag.KEY_RE,{"XZ-6"})) == ok


def test_keep_only_supported_sentence():
    assert er.relevant("Who owns AB-72?", "R owns AB-72. XY-3 is closed.", ag.KEY_RE, {"AB-72"}) == "R owns AB-72."


@pytest.mark.parametrize("phrase,order", [
    ("if @ freezes, would @ be at risk?",("x","y")),
    ("is @ in jeopardy if @ freezes?",("y","x")),
    ("لو @ وقفت هل @ في خطر",("x","y")),
    ("is @ affected by @",("y","x")),
])
def test_endpoint_roles(phrase,order):
    assert dc._roles(phrase,("x","y")) == order
