"""Measure GitHub retrieval against labeled lab tickets using their fixture bindings."""
import json
import os
import random

from syntrace_ai.graph.query_engine import AccessContext
from syntrace_ai.github import github_graph as gg


def evaluate(lab_dir, tenant, run_query, embed, projects=None, k=5, per_project=30, seed=3):
    summaries = json.load(open(os.path.join(lab_dir, "tawos_keys.json"), encoding="utf-8"))
    rng = random.Random(seed)
    report = {}
    for name in sorted(os.listdir(lab_dir)):
        if not name.endswith(".truth.json"):
            continue
        truth = json.load(open(os.path.join(lab_dir, name), encoding="utf-8"))
        project = truth["project"]
        if projects and project not in projects:
            continue
        files_of = {}
        for c in truth["commits"]:
            for key in c["keys"]:
                files_of.setdefault(key, set()).update(c["files"])
        keys = sorted({k2 for c in truth["commits"] for k2 in c["keys"]} |
                      {k2 for p in truth["pull_requests"] for k2 in p["keys"]})
        keys = [k2 for k2 in keys if summaries.get(k2, {}).get("summary")]
        rng.shuffle(keys)
        with open(os.path.join(lab_dir, f"{project}.events.jsonl"), encoding="utf-8-sig") as events:
            binding = json.loads(next(events))
        if binding["companyId"] != tenant:
            raise ValueError("lab fixture belongs to another tenant")
        ctx = AccessContext(tenant, (project,), github_projects=(binding["projectId"],),
                            allowed_github_binding_ids=(binding["bindingId"],),
                            can_read_github_code=True, can_read_github_activity=True)
        gg._VECTORS.clear()
        if keys and not gg._vectors(ctx, run_query):
            raise RuntimeError(
                f"{project}: no indexed GitHub vectors for the fixture binding. "
                "Replay the matching dataset and embed it before measuring recall.")
        hits, ranks = 0, []
        for key in keys[:per_project]:
            found = gg.search_code(summaries[key]["summary"].strip('"'), ctx, run_query, embed, k=k, min_score=0.0)
            rank = next((i + 1 for i, h in enumerate(found)
                         if key in (h.get("keys") or []) or (h.get("path") and h["path"] in files_of.get(key, ()))),
                        None)
            hits += rank is not None
            ranks.append(rank)
        n = len(ranks)
        report[project] = {"tickets": n, f"recall@{k}": round(hits / n, 3) if n else None,
                           "mrr": round(sum(1 / r for r in ranks if r) / n, 3) if n else None}
        gg._VECTORS.clear()
    return report
