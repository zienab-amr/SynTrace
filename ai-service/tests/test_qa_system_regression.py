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


def test_bounded_vector_cache(monkeypatch):
    monkeypatch.setattr(ss, '_CACHE', type(ss._CACHE)())
    monkeypatch.setattr(ss, 'run_query', lambda *a, **kw: [])
    for i in range(45):
        ss._load_vectors(NS(tenant_id=str(i), allowed_projects=('X',)))
    assert len(ss._CACHE) <= 32


def test_real_walk_concurrency(monkeypatch):
    gate = Barrier(4, timeout=12)
    def scripted(messages, terminal):
        if len(messages) == 2:
            key = messages[1]['content'].split()[-1]
            fn = NS(name='get_ticket', arguments=json.dumps({'key':key}))
            return NS(tool_calls=[NS(id='a', function=fn)], content='')
        gate.wait()
        return NS(tool_calls=[], content=messages[1]['content'].split()[-1] + ' is Open.')
    monkeypatch.setattr(ga, '_ask', scripted)
    monkeypatch.setattr(ga, 'get_workitem_card', lambda k,c: dict(key=k,status='Open', url=None))
    monkeypatch.setattr(ga, 'get_everything', lambda k,c: {'fields':{'status':'Open'}})
    monkeypatch.setattr(ga, 'get_children', lambda k,c: {})
    def request(i):
        key = 'APP-' + str(i)
        result = ga.answer('Show status of ' + key, NS(allowed_projects=('APP',), tenant_id=str(i)))
        trace = list(ga.TRACE)
        assert result and result['answer'] == key + ' is Open.'
        assert [json.loads(x['arguments'])['key'] for x in trace] == [key]
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(request, range(4)))
