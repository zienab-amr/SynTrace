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


def test_blank_provider_retries(monkeypatch):
    monkeypatch.setattr(ag, 'routes', lambda: ['first', 'second'])
    monkeypatch.setattr(ag, 'pick_ready_route', lambda pending: pending[0])
    monkeypatch.setattr(ag, 'count_tokens', lambda *a: None)
    def client(route):
        text = " " if route == 'first' else "verified"
        def create(**kw):
            return NS(choices=[NS(message=NS(content=text))])
        return NS(chat=NS(completions=NS(create=create))), route
    monkeypatch.setattr(ag, 'client_for', client)
    assert ag._complete('test') == 'verified'


@pytest.mark.parametrize('text,ok', [
    ('APP-42 is Open and assigned to Nadia.', True),
    ('APP-42 is Closed.', False),
    ('APP-42 is assigned to Sam.', False),
    ('APP-42 has 12 blockers.', False),
    ('APP-42 has 2 blockers.', True),
    ('APP-42 الحالة: Closed', False),
    ('APP-42 المسؤول: Sam', False),
    ('APP-42 is Closed and assigned to Nadia.', False),
    ('APP-99 is Open.', False),
    ('', False),
])
def test_claims(text, ok):
    facts = ['APP-42', 'Open', 'Nadia', '2 blockers']
    assert bool(ag.is_grounded(text, facts)) == ok
    walk = ga.Walk(NS(allowed_projects=['APP']))
    walk.urls['APP-42'] = None
    walk.read = 1
    walk.ticket_evidence = {'APP-42': {'status': 'Open', 'assignee': 'Nadia', 'blockers': ['APP-1','APP-2']}}
    assert bool(ga._checked(text, walk)) == ok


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


@pytest.mark.parametrize("status,expected", [(401, ["first"]), (403, ["first"]), (503, ["first","second"])])
def test_agent_route_policy(monkeypatch, status, expected):
    calls = []
    monkeypatch.setattr(ag, "routes", lambda: ["first","second"])
    monkeypatch.setattr(ag, "pick_ready_route", lambda pending: pending[0])
    monkeypatch.setattr(ag, "count_tokens", lambda *a: None)
    def client(route):
        def create(**kwargs):
            calls.append(route)
            if route == "first":
                exc = RuntimeError("provider")
                exc.status_code = status
                raise exc
            return NS(choices=[NS(message=NS(content="answer", tool_calls=[]))])
        return NS(chat=NS(completions=NS(create=create))), route
    monkeypatch.setattr(ag, "client_for", client)
    reply = ga._ask([], False)
    assert calls == expected
    assert bool(reply) == (status == 503)

def test_dependency_wording_is_not_status():
    assert ag.is_grounded("WEB-19 is blocked by API-5.", ["WEB-19","API-5"])
    assert not ag.is_grounded("WEB-19 is Blocked.", ["WEB-19","Open"])
    assert not ag.is_grounded("WEB-19 is blocked by API-5.", ["WEB-19"])
