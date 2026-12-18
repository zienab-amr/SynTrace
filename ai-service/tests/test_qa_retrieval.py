"""Disposable graph only. Fixed query vectors isolate ranking from model quality."""
import os
from uuid import uuid4

import pytest

from syntrace_ai.assistant import cache_version
from syntrace_ai.graph import semantic_search as ss
from syntrace_ai.graph.query_engine import AccessContext, run_query
from syntrace_ai.meetings import meeting_agent, meeting_notes


def test_meeting_rankers_reject_mismatched_dimensions(monkeypatch):
    rows = [({"uid": "u", "rkey": "QA-1", "summary": "example", "url": "u"}, [1.0], 1.0)]
    monkeypatch.setattr(ss, "_load_vectors", lambda ctx: rows)
    item = {"text": "example", "links": []}
    meeting_notes.suggest_links([item], None, embed=lambda _: [[1.0, 0.0]])
    assert not item["suggested"]
    assert not meeting_agent.similar_tickets(rows, [1.0, 0.0])


@pytest.fixture
def scope(monkeypatch):
    if os.getenv("NEO4J_INTEGRATION") != "1":
        pytest.skip("requires disposable Neo4j")
    tenant = "qa-" + uuid4().hex
    ctx = AccessContext(tenant, ("QA",))
    monkeypatch.setattr(ss, "_query_vector", lambda _: (1., 0.))
    monkeypatch.setattr(ss, "_CACHE", {})

    def add(i, vector, project="QA", other=False):
        t = tenant + "-other" if other else tenant
        key = f"{project}-{i}"
        run_query("CREATE (:WorkItem {tenant_id:$t, uid:$uid, key:$key, project_key:$p, "
                  "summary:'initial', embedding:$v})", t=t, uid=t+key, key=key, p=project, v=vector)
    try:
        run_query(cache_version.BUMP, tenant=tenant)
        yield ctx, add
    finally:
        run_query("MATCH (n) WHERE n.tenant_id IN $ts AND (n:WorkItem OR n:CacheVersion) DETACH DELETE n",
                  ts=[tenant, tenant+"-other"])


def test_skip_wrong_dimensions_and_zero(scope):
    ctx, add = scope
    add(1, [1.])
    add(2, [0., 0.])
    add(3, [1., 0.])
    assert [x["key"] for x in ss.semantic_search("q", ctx, min_score=0)] == ["QA-3"]


def test_current_metadata_even_without_bump(scope):
    ctx, add = scope
    add(1, [1., 0.])
    assert ss.semantic_search("q", ctx)[0]["summary"] == "initial"
    run_query("MATCH (w:WorkItem {tenant_id:$t}) SET w.summary='current'", t=ctx.tenant_id)
    assert ss.semantic_search("q", ctx)[0]["summary"] == "current"


def test_new_ticket_after_consumer_version_change(scope):
    ctx, add = scope
    add(1, [.8, .6])
    add(2, [1., 0.], other=True)
    add(3, [1., 0.], project="ZZ")
    assert [x["key"] for x in ss.semantic_search("q", ctx)] == ["QA-1"]
    add(4, [1., 0.])
    run_query(cache_version.BUMP, tenant=ctx.tenant_id)
    assert [x["key"] for x in ss.semantic_search("q", ctx)] == ["QA-4", "QA-1"]


def test_refill_past_three_removed_candidates(scope):
    ctx, add = scope
    for i in range(1, 5):
        add(i, [1., i/10])
    assert ss.semantic_search("q", ctx, k=1)[0]["key"] == "QA-1"
    run_query("MATCH (w:WorkItem {tenant_id:$t}) WHERE w.key <> 'QA-4' DETACH DELETE w", t=ctx.tenant_id)
    assert [x["key"] for x in ss.semantic_search("q", ctx, k=1)] == ["QA-4"]


def test_scoped_keyword_without_vector_and_nonfresh_cache(scope, monkeypatch):
    ctx, add = scope
    add(91, None)
    add(92, None, project="ZZ")
    add(93, None, other=True)
    calls = []
    def observed(query, **params):
        if "w.embedding AS emb" in query:
            calls.append(1)
        return run_query(query, **params)
    monkeypatch.setattr(ss, "run_query", observed)
    for _ in range(2):
        hits = ss.semantic_search("initial", ctx)
        assert [r["key"] for r in hits] == ["QA-91"]
        assert hits[0]["retrieval_source"] == "keyword_only"
    assert len(calls) == 1
