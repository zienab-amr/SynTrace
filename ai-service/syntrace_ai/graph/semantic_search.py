"""
semantic_search.py
بحث بالمعنى للأسئلة اللي من غير ticket key ("إيه التذاكر المتعلقة بالـ authentication؟").
الفلترة بـ tenant و allowed_projects بتحصل جوه الـ Cypher، قبل ما أي vector يتحسب أو يوصل للـ LLM.

  python semantic_search.py "tickets about login"     # بيطبع أعلى النتايج بالـ scores (للمعايرة)
"""
import logging
import functools
import math
import os
import re
import sys
import time
import threading

from syntrace_ai.graph.embeddings import embed_texts
from syntrace_ai.graph.query_engine import AccessContext, build_item, default_context, run_query

log = logging.getLogger("syntrace.search")

SEMANTIC_K = int(os.getenv("SEMANTIC_K", "10"))
# Calibrated with calibrate_search.py. Scores of related and unrelated questions overlap for
# Arabic questions on English tickets, so this only removes clear noise and the LLM picks the
# relevant tickets.
SEMANTIC_MIN_SCORE = float(os.getenv("SEMANTIC_MIN_SCORE", "0.35"))
CACHE_TTL = 60
KEYWORD_BOOST = float(os.getenv("SEMANTIC_KEYWORD_BOOST", "0.15"))
# A conservative lexical-only admission score, not a cosine similarity.
# All non-stopword tokens must match; partial matches do not qualify.
KEYWORD_ONLY_SCORE = 0.50
STOP_WORDS = {"the", "and", "for", "are", "about", "which", "what", "who", "tickets", "ticket", "with",
              "that", "this", "from", "have", "has", "show", "list", "any"}

# Bounds apply to retained cache entries, not the transient result of a graph query.
# Count scopes and vector cells (a proxy for memory, not a byte limit).
CACHE_MAX_SCOPES = 32
CACHE_MAX_CELLS = 4_194_304
_CACHE = {}
_CACHE_LOCK = threading.RLock()


def _cache_prune(now):
    for key in [key for key, (created, _, _) in _CACHE.items()
                if now - created >= CACHE_TTL]:
        del _CACHE[key]


def _cache_weight(items):
    # Charge at least one unit per row even for an empty/invalid vector.
    return sum(max(1, len(v)) for _, v, _ in items)


def _cache_lookup(key, version):
    with _CACHE_LOCK:
        now = time.monotonic()
        _cache_prune(now)
        if version is None:
            return None
        hit = _CACHE.get(key)
        if hit is None:
            return None
        if hit[2] != version:
            del _CACHE[key]
            return None
        _CACHE[key] = _CACHE.pop(key)
        return hit[1]


def _cache_store(key, items, version):
    weight = _cache_weight(items)
    with _CACHE_LOCK:
        now = time.monotonic()
        _cache_prune(now)
        _CACHE.pop(key, None)
        if CACHE_MAX_SCOPES <= 0 or weight > CACHE_MAX_CELLS:
            return
        total = sum(_cache_weight(entry[1]) for entry in _CACHE.values())
        while _CACHE and (len(_CACHE) >= CACHE_MAX_SCOPES or
                          total + weight > CACHE_MAX_CELLS):
            entry = _CACHE.pop(next(iter(_CACHE)))
            total -= _cache_weight(entry[1])
        _CACHE[key] = (now, items, version)


def _load_vectors(ctx: AccessContext):
    cache_key = (ctx.tenant_id, tuple(sorted(ctx.allowed_projects)))
    # Production asks request fresh reads. Do not reuse a stale candidate set.
    fresh = getattr(ctx, "require_fresh", False)
    from syntrace_ai.assistant import cache_version
    version = None if fresh else cache_version.token(ctx.tenant_id, run_query)
    hit = _cache_lookup(cache_key, version)
    if hit is not None:
        return hit
    rows = run_query(
        """
        MATCH (w:WorkItem {tenant_id: $tenant})
        WHERE w.project_key IN $allowed AND w.embedding IS NOT NULL
        OPTIONAL MATCH (w)-[:ASSIGNED_TO]->(p:Person)
        RETURN w.uid AS uid, w.key AS rkey, w.summary AS summary, w.status AS status, w.url AS url,
               w.project_key AS project, p.displayName AS assignee, w.embedding AS emb
        """, tenant=ctx.tenant_id, allowed=list(ctx.allowed_projects))
    items = []
    for r in rows:
        v = r["emb"]
        norm = math.sqrt(sum(x * x for x in v)) or 1.0
        items.append((r, v, norm))
    if version is not None:
        _cache_store(cache_key, items, version)
    return items


def _live_rows(uids, ctx):
    """Rehydrate current scoped metadata; cached rows are ranking candidates only."""
    rows = run_query(
        """
        MATCH (w:WorkItem {tenant_id: $tenant})
        WHERE w.project_key IN $allowed AND w.uid IN $uids
        OPTIONAL MATCH (w)-[:ASSIGNED_TO]->(p:Person)
        RETURN w.uid AS uid, w.key AS rkey, w.summary AS summary, w.status AS status, w.url AS url,
               w.project_key AS project, p.displayName AS assignee,
               w.embedding IS NULL AS missing_embedding
        """, tenant=ctx.tenant_id, allowed=list(ctx.allowed_projects), uids=uids)
    return {r["uid"]: r for r in rows}


def _keyword_scores(text, ctx):
    """Return (vector boosts, exact lexical-only matches) under the same scope.

    Keep the existing substring boost for embedded tickets. Missing embeddings
    use whole-token matches, not substrings, and require full word coverage.
    Patterns are passed as parameters, never concatenated into Cypher.
    """
    words = sorted({w for w in re.findall(r"\w{3,}", text.lower()) if w not in STOP_WORDS})
    if not words:
        return {}, set()
    patterns = [rf"(?Us).*\b{re.escape(word)}\b.*" for word in words]
    rows = run_query(
        """
        MATCH (w:WorkItem {tenant_id: $tenant})
        WHERE w.project_key IN $allowed
        OPTIONAL MATCH (w)-[:HAS_COMMENT]->(c:Comment {tenant_id: $tenant})
        WITH w, toLower(coalesce(w.summary, '') + ' ' + coalesce(w.description_text, '') + ' ' +
                        reduce(s = '', t IN collect(coalesce(c.text, '')) | s + ' ' + t)) AS body
        WITH w, CASE WHEN w.embedding IS NULL
            THEN size([pattern IN $patterns WHERE body =~ pattern])
            ELSE size([word IN $words WHERE body CONTAINS word]) END AS found
        WHERE found > 0
        RETURN w.uid AS uid, found, w.embedding IS NULL AS missing_embedding
        """, tenant=ctx.tenant_id, allowed=list(ctx.allowed_projects), words=words, patterns=patterns)
    boosts, missing = {}, set()
    for r in rows:
        if r.get("missing_embedding"):
            if r["found"] == len(words):
                missing.add(r["uid"])
        else:
            boosts[r["uid"]] = r["found"] / len(words)
    return boosts, missing


@functools.lru_cache(maxsize=512)
def _cached_vector(text):
    return tuple(embed_texts([text])[0])


def _query_vector(text):
    """A question's embedding. The same text gives the same vector, so it is computed once.
    Ticket vectors are not cached here; they come from the graph."""
    return _cached_vector(" ".join(text.split()))


def semantic_search(text, ctx: AccessContext, k=SEMANTIC_K, min_score=SEMANTIC_MIN_SCORE):
    """بترجّع list من الـ items (نفس شكل build_item) + score، الأعلى الأول."""
    if k <= 0 or not ctx.allowed_projects:
        return []
    items = _load_vectors(ctx)
    try:
        keywords, missing = _keyword_scores(text, ctx)
    except Exception as exc:   # the search still works on meaning alone
        log.warning("keyword search failed: %s", type(exc).__name__)
        keywords, missing = {}, set()
    # Missing vectors are not invalid vectors. Never use an incompatible
    # vector as a lexical-only candidate, even if it contains the words.
    items = [(r, v, n) for r, v, n in items if r["uid"] not in missing]
    scored = []
    compatible = 0
    if items:
        q = _query_vector(text)
        qn = math.sqrt(sum(x * x for x in q))
        if not q or not math.isfinite(qn) or qn == 0:
            raise ValueError("Invalid query embedding")
        for r, v, norm in items:
            if len(v) != len(q) or not math.isfinite(norm) or not any(v):
                continue
            compatible += 1
            meaning = sum(a * b for a, b in zip(q, v)) / (qn * norm)
            score = meaning + KEYWORD_BOOST * keywords.get(r["uid"], 0)
            if score >= min_score:
                scored.append((score, r, meaning))
        if not compatible:
            raise ValueError("No compatible document embeddings")
        if compatible != len(items):
            log.warning("Skipped %d incompatible document embeddings", len(items) - compatible)
    if KEYWORD_ONLY_SCORE >= min_score:
        scored.extend((KEYWORD_ONLY_SCORE, {"uid": uid, "keyword_only": True}, 0.0)
                      for uid in sorted(missing))
    scored.sort(key=lambda t: t[0], reverse=True)
    allowed = set(ctx.allowed_projects)
    hits = []
    # A stale candidate may have been deleted or moved out of scope. Keep
    # scanning the finite ranked set in batches until k live results exist.
    batch_size = max(64, k * 3)
    for start in range(0, len(scored), batch_size):
        candidates = scored[start:start + batch_size]
        live = _live_rows([r["uid"] for _, r, _ in candidates], ctx)
        for score, cached, meaning in candidates:
            r = live.get(cached["uid"])
            if r is None or r["project"] not in allowed:
                continue
            # A lexical-only candidate must still lack an embedding at hydration.
            if cached.get("keyword_only") and not r.get("missing_embedding"):
                continue
            if not cached.get("keyword_only") and r.get("missing_embedding"):
                continue  # do not rank a removed embedding from the vector cache
            item = build_item(r["rkey"], r["summary"], r["status"], r["url"],
                              r["assignee"], r["project"], allowed)
            item["score"] = round(score, 3)
            item["meaning_score"] = round(meaning, 3)
            if cached.get("keyword_only"):
                item["retrieval_source"] = "keyword_only"
            hits.append(item)
            if len(hits) >= k:
                return hits
    return hits


if __name__ == "__main__":
    query = " ".join(sys.argv[1:]) or "authentication"
    for h in semantic_search(query, default_context(), k=10, min_score=0.0):
        print(f"{h['score']:.3f}  {h['key']:<14} {h['summary']}")