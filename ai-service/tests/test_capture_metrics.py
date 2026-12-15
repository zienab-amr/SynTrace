from score_capture import score


def test_mixed_words_latency_duplicates_and_undefined_metrics():
    row = dict(reference="محتاجين login سريع", transcript="محتاجين LOGIN!", latencyMs=200,
               suggestions=dict(expected=["x","y"], observed=["x","x","z"]),
               requirements=dict(expected=[], observed=[]))
    result = score([row])
    assert result["wordErrorRate"] == 0.33333
    assert result["suggestions"] == {"precision": 0.33333, "recall": 0.5}
    assert result["requirements"] == {"precision": None, "recall": None}
    assert result["p95Ms"] == 200
    assert score([])["p50Ms"] is None
