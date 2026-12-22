from unittest.mock import patch

import pytest

from syntrace_ai.assistant import temporal_plan as tp


def answer(a, b, op=tp.Operation.ELAPSED):
    return tp.render(tp.Plan(op), dict(key="DEMO-7", created=a, resolved=b), False)


def test_offset_and_fractional_seconds():
    assert "0d 00:00:00.125000" in answer("2020-03-01T00:00:00+02:00", "2020-02-29T22:00:00.125Z")
    assert "0d 00:00:00" in answer("2020-01-01T00:00Z", "2020-01-01T00:00Z")


@pytest.mark.parametrize("bad", [None, "unknown", "2019-01-01", "2019-01-01T00:00:00"])
def test_incomplete_interval(bad):
    text = answer("2018-01-01T00:00Z", bad)
    assert "Cannot verify" in text and "Elapsed" not in text


def test_order_does_not_use_absolute_difference():
    pair = ("2020-03-01T00:00Z", "2020-02-29T20:00Z")
    assert "Inconsistent" in answer(*pair)
    assert "Yes," in answer(*pair, tp.Operation.ORDER)


@pytest.mark.parametrize("text", [
    "how long to resolve @ and @", "how long to resolve @ in business days",
    "from comments only how long to resolve @", "how long since @ was reopened",
    "how long to resolve @ after it was assigned", "مين حل @ وامتى اتحلت",
    "how long to resolve @ and who owns it", "how long until @ was resolved last week",
    "how long to resolve @ according to meeting notes", "how long before @ was resolved by joe",
])
def test_out_of_scope(text):
    with patch.object(tp.semantic_plan, "classify_read") as model:
        assert tp.plan(text) is None
        model.assert_not_called()


def test_semantic_decline():
    with patch.object(tp.semantic_plan, "classify_read", return_value=tp.Operation.OTHER):
        assert tp.plan("how long from filing @ until the fix was resolved in staging") is None


def test_changed_evidence_changes_result():
    start = "2020-01-01T00:00Z"
    assert "1d 00:00:00" in answer(start, "2020-01-02T00:00Z")
    assert "2d 02:00:00" in answer(start, "2020-01-03T02:00Z")
