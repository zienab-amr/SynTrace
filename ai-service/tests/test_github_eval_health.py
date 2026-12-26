import json
import pytest
import github_retrieval_eval as evaluator


def test_unindexed_fixture_is_not_a_zero_recall_score(tmp_path, monkeypatch):
    for name, data in {
        "tawos_keys.json": {"P-1": {"summary": "test"}},
        "P.truth.json": {"project": "P", "commits": [{"keys": ["P-1"], "files": []}], "pull_requests": []},
        "P.events.jsonl": {"companyId": "test", "projectId": "p", "bindingId": "b"},
    }.items():
        (tmp_path / name).write_text(json.dumps(data))
    monkeypatch.setattr(evaluator.gg, "_vectors", lambda *args: [])
    with pytest.raises(RuntimeError, match="no indexed"):
        evaluator.evaluate(tmp_path, "test", None, None)
    monkeypatch.setattr(evaluator.gg, "_vectors", lambda *args: [1])
    monkeypatch.setattr(evaluator.gg, "search_code", lambda *args, **kwargs: [])
    assert evaluator.evaluate(tmp_path, "test", None, None)["P"]["recall@5"] == 0


def test_mixed_embedding_models_are_not_silently_truncated(monkeypatch):
    monkeypatch.setattr(evaluator.gg, "_vectors", lambda *args: [("commit", {}, [1, 0], 1)])
    with pytest.raises(ValueError, match="dimensions"):
        evaluator.gg._by_meaning("q", None, None, lambda texts: [[1]], 5, 0)
