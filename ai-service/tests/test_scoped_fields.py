from syntrace_ai.assistant import evidence_relevance as ev, answer_generator as ag, people_read
import pytest

@pytest.mark.parametrize("text,ok",[
    ("OP-9 is blocked by OP-8 pending review.",False),
    ("OP-9 is open and blocked by OP-8.",False),
    ("OP-9 is blocked by OP-8 (open).",True),
    ("OP-8 is still open and blocks OP-9.",True),
    ("OP-8 is not open and blocks OP-9.",False)])
def test_status_must_belong_to_blocker(text,ok):
    assert bool(ev.relevant("Which open issues block OP-9?",text,ag.KEY_RE,{"OP-9"})) is ok

def test_author_only_never_requires_body():
    card=dict(key="K-1",assignee="Someone",latest=[dict(created="2025-12-12",author="Ren",text="a"*5000)])
    lines=people_read.latest_lines(card,False,False,author_only=True)
    assert "Ren" in lines[0] and "aaaa" not in lines[0]
    assert people_read.latest_lines(card,False,False) is None
