"""Offline boundary tests for deterministic answers and shared request limits."""
import pytest
from syntrace_ai.assistant import answer_generator as ag, cancel, structured_read, timing
from syntrace_ai.graph import query_engine as graph

CTX = graph.AccessContext("org", ("OPS", "WEB"))


@pytest.fixture
def data(monkeypatch):
    def card(key, ctx):
        assert ctx is CTX
        return dict(key=key, project=key.split("-")[0], status="Active", assignee="Salma",
                    status_category="indeterminate", url="https://example.invalid/" + key)
    rows = [dict(card("WEB-7", CTX), outgoing=False, relation="BLOCKS"),
            dict(card("WEB-8", CTX), outgoing=True, relation="BLOCKS")]
    monkeypatch.setattr(graph, "get_workitem_card", card)
    monkeypatch.setattr(graph, "get_all_relations", lambda k, ctx: rows)
    return rows


def read(q):
    return structured_read.structured(q, CTX, ag.KEY_RE, False)


@pytest.mark.parametrize("q", [
    "مين ماسك OPS-42 وحالتها ايه؟", "min massek OPS-42 w el status?",
    "Who owns ops-42 and what's the current status?", "ما حالة OPS-42 ومن المسئول عنها؟"])
def test_multilingual(q, data):
    r = ag._ticket_field_answer(q, CTX)
    assert "Salma" in r["answer"] and "Active" in r["answer"]
    assert [x["key"] for x in r["links"]] == ["OPS-42"]


@pytest.mark.parametrize("q", [
    "Who owned OPS-42 last year?", "Who doesn't own OPS-42?", "Why is OPS-42 blocked?",
    "Which tickets block OPS-42 according to email?", "What blocks OPS-42 and WEB-7?",
    "Compare status and owner of OPS-42 and HR-6", "What blocks OPS-42 except WEB-7?",
    "Who owns OPS-42 and what was its status yesterday?", "What blocks HR-7?",
    "Compare status and owner of OPS-42 and OPS-42", "Which blockers of OPS-42 and WEB-7 are unfinished?"])
def test_leave_complex_or_out_of_scope_to_existing_router(q, data):
    assert read(q) is None
    assert ag._ticket_field_answer(q, CTX) is None


def test_direction_and_filter(data):
    assert "WEB-7 blocks OPS-42" in read("What blocks OPS-42?")["answer"]
    assert "OPS-42 blocks WEB-8" in read("What does OPS-42 block?")["answer"]
    r = read("Which tickets blocking OPS-42 are not done? Show their assignees.")
    assert {x["key"] for x in r["links"]} == {"WEB-7", "OPS-42"}
    assert "WEB-8" not in r["answer"]


@pytest.mark.parametrize("changes", [dict(incomplete=True), dict(restricted=True), dict(key="HR-1"),
                                     dict(url=None), dict(outgoing=None)])
def test_unsafe_evidence(data, changes):
    data[0].update(changes)
    assert read("What blocks OPS-42?") is None


def test_truncation_and_duplicates(data):
    data.append(data[0])
    assert read("What blocks OPS-42?") is None
    data.extend([data[1]] * graph.MAX_RESULTS)
    assert read("What blocks OPS-42?") is None


def test_budget_is_shared_and_reset(monkeypatch):
    monkeypatch.setattr(cancel, "MAX_ATTEMPTS", 2)
    for i in range(2):
        token = cancel.start(str(i), 30)
        try:
            with timing.groq_call("agent", "first"):
                timing.groq_request(None)
                timing.groq_request(None)
            with pytest.raises(cancel.BudgetExhausted):
                with timing.groq_call("stream", "fallback"):
                    pytest.fail("over budget")
        finally:
            cancel.finish(token)


def test_cancel_during_wait_and_cumulative_limit(monkeypatch):
    monkeypatch.setattr(cancel, "MAX_BACKOFF", 1)
    token = cancel.start("p0-cancel", 30)
    try:
        cancel.retry_pause(.5, lambda t: None)
        with pytest.raises(cancel.BudgetExhausted):
            cancel.retry_pause(.75, lambda t: pytest.fail("over budget"))
        with pytest.raises(cancel.Cancelled):
            cancel.retry_pause(.5, lambda t: cancel.cancel("p0-cancel"))
    finally:
        cancel.finish(token)

def test_unaffordable_wait_preserves_local_fallback(monkeypatch):
    monkeypatch.setattr(cancel, "MAX_BACKOFF", 3)
    monkeypatch.setattr(ag, "cooldown_remaining", lambda route: 10)
    monkeypatch.setattr(ag, "sleep", lambda t: pytest.fail("unnecessary wait"))
    token = cancel.start("retry-check", 75)
    try:
        assert ag.pick_ready_route(["main", "fallback"]) is None
        monkeypatch.setattr(ag, "cooldown_remaining", lambda route: 10 if route == "main" else 0)
        assert ag.pick_ready_route(["main", "fallback"]) == "fallback"
    finally:
        cancel.finish(token)


def test_embedding_deadline_applies_only_to_ask(monkeypatch):
    from syntrace_ai.graph import embeddings
    seen = []
    def post(*args, timeout, **kwargs):
        seen.append(timeout)
        raise embeddings.requests.RequestException("offline")
    monkeypatch.setattr(embeddings.requests, "post", post)
    token = cancel.start("embed-check", 1)
    try:
        with pytest.raises(embeddings.EmbeddingError):
            embeddings._post(["text"])
    finally:
        cancel.finish(token)
    with pytest.raises(embeddings.EmbeddingError):
        embeddings._post(["text"])
    assert 0 < seen[0] <= 1 and seen[1] == embeddings.EMBED_TIMEOUT
