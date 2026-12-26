"""Local Ollama response contract. No model requests."""
from unittest.mock import Mock

import pytest

from syntrace_ai.graph import embeddings as em


def response(payload, status=200):
    obj = Mock(status_code=status, ok=status < 400, text="synthetic")
    obj.json.return_value = payload
    return obj


@pytest.mark.parametrize("payload", [
    None, [], {"embeddings": [None]}, {"embeddings": [[]]}, {"embeddings": [[0, 0]]},
    {"embeddings": [[True]]}, {"embeddings": [["1"]]}, {"embeddings": [[float("inf")]]},
    {"embeddings": [[10**400]]}, {"embeddings": [[1], [2]]},
])
def test_bad_payload_is_a_domain_error(monkeypatch, payload):
    monkeypatch.setattr(em.requests, "post", Mock(return_value=response(payload)))
    with pytest.raises(em.EmbeddingError):
        em.embed_texts(["one"])


def test_same_batch_dimension(monkeypatch):
    monkeypatch.setattr(em.requests, "post", Mock(return_value=response({"embeddings": [[1], [1, 0]]})))
    with pytest.raises(em.EmbeddingError):
        em.embed_texts(["one", "two"])


def test_invalid_json(monkeypatch):
    obj = response(None)
    obj.json.side_effect = ValueError("invalid")
    monkeypatch.setattr(em.requests, "post", Mock(return_value=obj))
    with pytest.raises(em.EmbeddingError):
        em.embed_texts(["one"])


@pytest.mark.parametrize("code", [401, 403, 429, 503])
def test_service_failure_does_not_multiply_requests(monkeypatch, code):
    post = Mock(return_value=response(None, code))
    monkeypatch.setattr(em.requests, "post", post)
    with pytest.raises(em.EmbeddingError) as exc:
        list(em.embed_batches(["a", "b"]))
    assert exc.value.status == code
    post.assert_called_once()


def test_shortening_does_not_duplicate_lengths(monkeypatch):
    post = Mock(return_value=response(None, 413))
    monkeypatch.setattr(em.requests, "post", post)
    assert em._embed_one_by_one("x"*1000)[0] is None
    assert [len(c.kwargs["json"]["input"][0]) for c in post.call_args_list] == [1000, 500]
