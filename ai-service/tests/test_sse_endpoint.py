"""Actual FastAPI app and SSE protocol over in-process ASGI transport.
The model/guarded answer and organization service are fakes. Authorization contract,
route, worker, event queue, cancellation registry, and framing are the app's own.
No HTTP server, external services or credentials required.
"""
import json
import os
import unittest
from uuid import uuid4
from types import SimpleNamespace as NS
from unittest.mock import patch
from fastapi import HTTPException
from fastapi.testclient import TestClient
from syntrace_ai.api import ai_service as api
from syntrace_ai.assistant import cancel, streaming

BODY = {
    'question':'What is the status of QA-1?', 'companyId':'qa-company',
    'employeeId':'qa-employee', 'conversationId':'qa-chat', 'history':[],
    'featureAuthorization': {'contractVersion':1, 'authorizationRevision':'qa-rev',
       'effectivePermissions':['Assistant.Use','Projects.Read','Jira.Read'],
       'sourceScopes':{'jiraProjectKeys':['QA']}}
}
KEY = 'qa-only-not-a-real-key'


def frames(text):
    result=[]
    for block in text.replace('\r\n','\n').split('\n\n'):
        if not block.strip(): continue
        event=[x[7:] for x in block.splitlines() if x.startswith('event: ')]
        data=[x[6:] for x in block.splitlines() if x.startswith('data: ')]
        if len(event)!=1 or not data:
            raise AssertionError('Malformed SSE frame')
        result.append((event[0],json.loads('\n'.join(data))))
    return result


class Endpoint(unittest.TestCase):
    def setUp(self):
        self.client=TestClient(api.app)
        self.addCleanup(self.client.close)
        for p in (patch.dict(os.environ,{'AI_API_KEY':KEY}),
                  patch.object(api,'_check_organization',side_effect=lambda company,expected=None: 'rev-1' if expected is None else expected)):
            p.start();self.addCleanup(p.stop)
        self.cid='qa-sse-'+uuid4().hex
        self.headers={'X-Internal-Api-Key':KEY,'X-Correlation-Id':self.cid}

    def guard(self, chunks=(), answer='QA-1 is Open.', error=None, cancelled=False):
        def fake(request, cid, *args, **kwargs):
            self.assertEqual(cid,self.cid)
            for chunk in chunks: streaming.sink.get()(chunk)
            if cancelled:
                cancel.cancel(cid)
                raise cancel.Cancelled(cid)
            if error is not None: raise error
            return api.AskResponse(status='ok',answer=answer,links=[],correlationId=cid,source='agent')
        return fake

    def call(self, fake=None, body=None, headers=None):
        with patch.object(api,'_guarded_answer',side_effect=fake if fake is not None else AssertionError('guard must not run')) as guard:
            response=self.client.post('/ask/stream',json=BODY if body is None else body,headers=self.headers if headers is None else headers)
        return response,guard.call_count

    def events(self, fake):
        r,n=self.call(fake)
        self.assertEqual(r.status_code,200,r.text)
        self.assertIn('text/event-stream',r.headers['content-type'])
        self.assertEqual(r.headers.get('cache-control'),'no-store')
        self.assertEqual(n,1)
        e=frames(r.text)
        self.assertTrue(e)
        self.assertEqual(e[0][0],'started')
        self.assertTrue(all(data.get('correlationId')==self.cid for _,data in e))
        self.assertEqual(sum(k in ('completed','error','cancelled') for k,_ in e),1)
        return e

    def successful(self, e, answer):
        self.assertEqual(e[-1][0],'completed')
        self.assertTrue(all(k=='delta' for k,_ in e[1:-1]))
        self.assertEqual(''.join(v['text'] for k,v in e if k=='delta'),answer)
        self.assertEqual(e[-1][1]['answer'],answer)
        self.assertEqual(e[-1][1]['status'],'ok')

    def failed(self,e,terminal='error'):
        self.assertEqual([k for k,v in e],['started',terminal])
        self.assertEqual(e[-1][1],{'correlationId':self.cid})

    def provider_guard(self, chunks, reject_key=False):
        # Real streaming.generate, fake provider transport and test-only validator.
        from syntrace_ai.assistant import answer_generator as ag
        class Stream:
            def __enter__(self): return self
            def __exit__(self,*exc): self.close()
            def close(self): pass
            def __iter__(self):
                for part in chunks:
                    yield NS(choices=[NS(delta=NS(content=part))])
        def fake(request,cid,*args,**kwargs):
            token=cancel.start(cid,seconds=30,register=False)
            try:
                client=NS(chat=NS(completions=NS(create=lambda **kw:Stream())))
                def validate(text):
                    if reject_key and 'QA-999' in text:raise ValueError('test validator rejected key')
                with patch.object(ag,'routes',return_value=['qa-fake']), \
                     patch.object(ag,'pick_ready_route',side_effect=lambda routes:routes[0]), \
                     patch.object(ag,'client_for',return_value=(client,'qa-fake')), \
                     patch.object(ag,'call_timeout',return_value=5):
                    answer=streaming.generate([],validate)
                return api.AskResponse(status='ok',answer=answer,links=[],correlationId=cid,source='agent')
            finally:cancel.finish(token)
        return fake

    def test_real_stream_generator_success(self):
        self.successful(self.events(self.provider_guard(['QA-1 is Open. ','Alice is assigned.'])),
                        'QA-1 is Open. Alice is assigned.')
    def test_real_stream_generator_late_rejection(self):
        self.failed(self.events(self.provider_guard(['QA-1 is Open. ','QA-999 is Done. '],True)))
    def test_oversized_provisional_buffer(self):
        self.failed(self.events(self.guard(['x'*100001],answer='x'*100001)))
    def test_missing_correlation(self):
        r,n=self.call(headers={'X-Internal-Api-Key':KEY})
        self.assertEqual((r.status_code,n),(422,0))

    def test_provider_success(self):
        self.successful(self.events(self.guard(['QA-1 ','is Open.'])),'QA-1 is Open.')
    def test_template_arabic(self):
        s='حالة التذكرة مفتوحة.'
        self.successful(self.events(self.guard(answer=s)),s)
    def test_empty_answer(self):
        self.successful(self.events(self.guard(answer='')),'')
    def test_large_unicode_answer(self):
        s='أ😀'*8501
        e=self.events(self.guard([s],s)); self.successful(e,s)
        self.assertGreater(sum(k=='delta' for k,v in e),1)
    def test_late_provider_failure(self):
        self.failed(self.events(self.guard(['provisional text'],error=RuntimeError('provider failed'))))
    def test_final_validation_failure(self):
        self.failed(self.events(self.guard(['provisional text'],error=ValueError('invalid evidence'))))
    def test_mismatched_final_answer(self):
        self.failed(self.events(self.guard(['QA-1 is Done.'])))
    def test_timeout_after_partial(self):
        self.failed(self.events(self.guard(['partial'],error=cancel.TimeUp())))
    def test_cancelled_after_partial(self):
        self.failed(self.events(self.guard(['partial'],cancelled=True)),'cancelled')
    def test_late_guard_denial(self):
        self.failed(self.events(self.guard(['partial'],error=HTTPException(403,'denied'))))
    def test_late_guard_conflict(self):
        self.failed(self.events(self.guard(['partial'],error=HTTPException(409,'superseded'))),'cancelled')
    def test_revision_revoked_before_delivery(self):
        def revision(company,expected=None):
            if expected is not None:raise HTTPException(403,'revoked')
            return 'rev-1'
        with patch.object(api,'_check_organization',side_effect=revision):
            self.failed(self.events(self.guard(['QA-1 is Open.'])))
    def test_invalid_internal_key(self):
        r,n=self.call(headers={**self.headers,'X-Internal-Api-Key':'bad'})
        self.assertEqual((r.status_code,n),(401,0))
    def test_missing_feature_authorization(self):
        r,n=self.call(body={k:v for k,v in BODY.items() if k!='featureAuthorization'})
        self.assertEqual((r.status_code,n),(403,0))
    def test_missing_assistant_permission(self):
        body={**BODY,'featureAuthorization':{**BODY['featureAuthorization'],'effectivePermissions':['Jira.Read']}}
        r,n=self.call(body=body); self.assertEqual((r.status_code,n),(403,0))
    def test_organization_denied_at_start(self):
        with patch.object(api,'_check_organization',side_effect=HTTPException(403,'denied')):
            r,n=self.call();self.assertEqual((r.status_code,n),(403,0))
    def test_duplicate_correlation_refused(self):
        with patch.object(api,'_streams',{self.cid}):
            r,n=self.call();self.assertEqual((r.status_code,n),(409,0))
    def test_capacity_refused(self):
        with patch.object(api,'BACKGROUND_WORKERS',0):
            r,n=self.call();self.assertEqual((r.status_code,n),(429,0))

if __name__=='__main__': unittest.main(verbosity=2)
