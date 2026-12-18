"""Controlled regressions for the full modules with synthetic provider and data."""
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from types import SimpleNamespace as NS
import json
import pytest
from syntrace_ai.assistant import answer_generator as ag, cancel, graph_agent as ga
from syntrace_ai.graph import semantic_search as ss


def test_active_cancel_survives_pressure(monkeypatch):
    monkeypatch.setattr(cancel, 'MAX_IDS', 2)
    token = cancel.start("pressure")
    try:
        cancel.cancel("pressure")
        for i in range(4):
            cancel.cancel("pressure-" + str(i))
        with pytest.raises(cancel.Cancelled):
            cancel.check()
    finally:
        cancel.finish(token)
