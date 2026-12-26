import contextvars
from datetime import datetime, timedelta, timezone
from unittest import mock

import pytest
from syntrace_ai.assistant import cancel, llm_client
from syntrace_ai.api import ai_service as api
from syntrace_ai.github import github_graph as gg
from syntrace_ai.graph.query_engine import AccessContext
from syntrace_ai.workers import knowledge_worker as kw, ai_consumer as jira


def test_latest_conversation_wins_and_other_tenant_is_independent():
    scope = ("tenant-a", "employee-a", "chat-a")
    old, new = contextvars.Context(), contextvars.Context()
    t1 = old.run(cancel.start, "remaining-old", 60, scope)
    t2 = new.run(cancel.start, "remaining-new", 60, scope)
    try:
        with pytest.raises(cancel.Cancelled):
            old.run(cancel.check)
        new.run(cancel.check)
        other = contextvars.Context()
        t3 = other.run(cancel.start, "remaining-other", 60, ("tenant-b", "employee-a", "chat-a"))
        other.run(cancel.check)
        new.run(cancel.check)
        other.run(cancel.finish, t3)
    finally:
        old.run(cancel.finish, t1)
        new.run(cancel.finish, t2)


def test_fresh_context_does_not_use_saved_answer(monkeypatch):
    monkeypatch.setattr(api, "CACHE_SECONDS", 600)
    monkeypatch.setattr(api, "_answers", {})
    responses = iter([{"status":"ok", "answer":"old", "links":[]}, {"status":"ok", "answer":"new", "links":[]}])
    monkeypatch.setattr(api, "generate_answer_result", lambda *args: next(responses))
    ctx = AccessContext("t", ("ABC",), require_fresh=True)
    assert api._cached_answer("Status ABC-1?", ctx)["answer"] == "old"
    assert api._cached_answer("Status ABC-1?", ctx)["answer"] == "new"
    assert not api._answers


def test_identity_mapping_uses_employee_and_stable_id_not_names():
    rows = [{"employeeId":"e1", "gitHubUserId":9, "jiraAccountId":"j1", "gitHubLogin":"same"},
            {"employeeId":"e2", "gitHubUserId":10, "jiraAccountId":"j2", "gitHubLogin":"same"}]
    clean = gg.identity_rows("tenant-a", rows)
    assert [(r["employee_id"],r["github_id"],r["jira_account_id"]) for r in clean] == [("e1",9,"j1"),("e2",10,"j2")]
    assert not gg.identity_rows("tenant-a", [rows[0], dict(rows[1], gitHubUserId=9)])
    assert gg.identity_rows("tenant-a", [rows[0], rows[0]]) == [clean[0]]
    assert gg.identity_rows("tenant-b", rows)[0]["uid"] != clean[0]["uid"]
    assert not gg.identity_rows("tenant-a", [{"gitHubUserId":9}])


def test_personal_github_query_uses_id_and_fails_closed():
    run = mock.Mock(return_value=[{"total":0,"items":[]}])
    ctx = AccessContext("t", ("ABC",), syntrace_projects=("p",), allowed_github_binding_ids=("b",))
    gg.activity(ctx, run, author_id="9", kind="commit")
    assert run.call_args.kwargs["author_id"] == 9
    assert "n.author_id = $author_id" in run.call_args.args[0]
    run.reset_mock()
    gg.activity(ctx, run, author_id="not-an-id", kind="commit")
    run.assert_not_called()


@pytest.mark.parametrize("mode,source,expected", [
    ("Online","ManualNotes","knowledge_online_manualnotes"),
    ("InPerson","Transcript","knowledge_inperson_transcript"),
    ("Online",None,"knowledge_online_unknown"),
    ("InPerson","LiveTranscript","knowledge_inperson_livetranscript"),
])
def test_metadata_mode_source_independent(mode,source,expected):
    job={"kind":"MeetingNotes","meetingMode":mode,"meetingSourceType":source,"meetingAt":"2026-11-30T10:00:00Z"}
    assert kw.extraction_kind(job) == expected
    from syntrace_ai.meetings import meeting_notes as mn
    with mock.patch.object(mn,"extract_items",return_value=([],0)) as extraction:
        kw.extraction_body(job,"The client needs a login screen.",None)
    assert extraction.call_args.args[2] == expected
    assert extraction.call_args.args[4] == job["meetingAt"]


def test_claim_conflict_empty_and_pdf_attempt():
    http=mock.Mock()
    def response(code,body=None,content=b""):
        r=mock.Mock(status_code=code,content=content); r.json.return_value=body; return r
    job={"id":"s","version":1,"attemptId":"a","leaseUntilUtc":"2099-01-01T00:00:00Z"}
    http.request.side_effect=[response(409),response(200,job),response(200,content=b"pdf"),response(204)]
    backend=kw.Backend("https://backend.invalid","test",session=http)
    assert backend.claim("c") == job
    assert backend.pdf("c","s",1,"a") == b"pdf"
    assert backend.claim("c") is None
    calls=http.request.call_args_list
    assert calls[0].args[0] == "POST" and calls[0].args[1].endswith("/claim")
    assert calls[2].kwargs["params"] == {"companyId":"c","attemptId":"a"}


def test_claim_sequential_and_conflict_does_not_resubmit(monkeypatch):
    backend=mock.Mock()
    jobs=[{"id":x,"version":1,"attemptId":"a-"+x,"leaseUntilUtc":(datetime.now(timezone.utc)+timedelta(minutes=20)).isoformat(),"kind":"Requirements","text":"content"} for x in ("one","two")]
    order=[]
    iterator=iter(jobs+[None])
    def claim(_):
        job=next(iterator); order.append(("claim",job and job["id"])); return job
    def submit(company,source,version,body):
        order.append(("submit",source)); assert body["attemptId"] == "a-"+source
        return 409 if source == "one" else 204
    backend.claim.side_effect=claim
    backend.submit.side_effect=submit
    monkeypatch.setattr(kw,"extraction_body",lambda *a,**k:{"items":[]})
    assert kw.process_pending(backend,"c") == 1
    assert order == [("claim","one"),("submit","one"),("claim","two"),("submit","two"),("claim",None)]


def test_expired_lease_never_submits(monkeypatch):
    backend=mock.Mock()
    backend.claim.side_effect=[{"id":"s","version":1,"attemptId":"a","leaseUntilUtc":"2000-01-01T00:00:00Z"},None]
    assert kw.process_pending(backend,"c") == 0
    backend.submit.assert_not_called()


def test_retry_after_hint_is_bounded_and_scoped():
    token=llm_client.reset_retry_hint()
    try:
        llm_client.remember_retry_after({"Retry-After":"75.1"})
        assert kw.retry_seconds(llm_client.retry_hint()) == 76
        llm_client.remember_retry_after({"retry-after":"99999"})
        assert kw.retry_seconds(llm_client.retry_hint()) == 3600
    finally:
        llm_client.restore_retry_hint(token)
    assert kw.retry_seconds(None) == 60


def test_split_topology_exact_bindings_and_no_legacy_queue():
    old=jira.jira_settings(False)
    assert len(old)==1 and old[0].bindings == ("jira.#","ai.#")
    live, history=jira.jira_settings(True)
    assert live.queue=="syntrace.ai.jira.realtime"
    assert history.queue=="syntrace.ai.jira.backfill"
    assert live.bindings==("jira.#","ai.company.#")
    assert history.bindings==("ai.import.#",)
    for cfg in (live,history):
        assert cfg.retry_exchange==cfg.queue+".retry.exchange"
        assert cfg.dead_exchange==cfg.queue+".dlx"
        channel=mock.Mock(); jira.declare_topology(channel,cfg)
        bound=[call.args for call in channel.queue_bind.call_args_list if call.args[0]==cfg.queue]
        assert bound==[(cfg.queue,cfg.exchange,r) for r in cfg.bindings]
        assert all(args[-1]!="ai.#" for args in bound)


def test_historical_correlation_required_and_conflicts_rejected(monkeypatch):
    monkeypatch.setattr(jira.lifecycle, "revision", lambda company: "initial")
    import json
    catalog=mock.Mock()
    processor=jira.EventProcessor(catalog=catalog,historical=True)
    event={"companyId":"t","cloudId":"site","eventType":"FieldCatalog","payload":{"fields":[]}}
    assert processor.process(json.dumps(event).encode()).action=="dead"
    assert processor.process(json.dumps(dict(event,correlationId="a")).encode(),"b").action=="dead"
    assert processor.process(json.dumps(event).encode(),"run-1").action=="ack"
    catalog.save_run.assert_called_once_with("t","site","run-1",[])
    assert jira.CatalogStore._run_uid("t","site","run-1")!=jira.CatalogStore._run_uid("t","site","run-2")


def test_historical_snapshot_uses_its_run_catalog(monkeypatch):
    monkeypatch.setattr(jira.lifecycle, "revision", lambda company: "initial")
    import json
    catalog=mock.Mock()
    catalog.get_run.return_value={"customfield_1": {"name":"Priority"}}
    session=mock.MagicMock()
    session.__enter__.return_value=session
    session.execute_write.side_effect=lambda work: work(mock.Mock())
    ingest=mock.Mock()
    monkeypatch.setattr(jira.ingest,"upsert_issue_detailed",ingest)
    monkeypatch.setattr(jira.cache_version,"bump",lambda *a:None)
    processor=jira.EventProcessor(session_factory=lambda:session,catalog=catalog,historical=True)
    event={"companyId":"t","cloudId":"site","eventType":"IssueSnapshot","payload":{"key":"ABC-1"}}
    assert processor.process(json.dumps(event).encode(),"run-1").action=="ack"
    catalog.get_run.assert_called_once_with("t","site","run-1")
    assert ingest.call_args.kwargs["field_meta"] == catalog.get_run.return_value
    catalog.get.assert_not_called()
    completed={"companyId":"t","cloudId":"site","eventType":"ImportCompleted"}
    assert processor.process(json.dumps(completed).encode(),"run-1").action=="ack"
    catalog.mark_completed.assert_called_once_with("t","site","run-1")


def test_published_metadata_is_saved_and_rendered(monkeypatch):
    calls=[]
    tx=mock.Mock()
    tx.run.side_effect=lambda q,**p:calls.append((q,p))
    session=mock.MagicMock()
    session.__enter__.return_value=session
    session.execute_write.side_effect=lambda work:work(tx)
    driver=mock.Mock();driver.session.return_value=session
    monkeypatch.setattr("syntrace_ai.graph.query_engine.get_driver",lambda:driver)
    view={"source":{"id":"s","kind":"MeetingNotes","title":"Notes","publishedVersion":1},
          "meetingMode":"Online","meetingAt":"2026-11-30T10:00:00Z","meetingSourceType":"ManualNotes","mediaType":"Text",
          "evidence":[{"id":"e","kind":"Decision","text":"Use SQL","quote":"Use SQL","decision":"Approved"}]}
    assert kw.index_published("t","p",view,embed=lambda texts:[[1.,0.]])==1
    props=next(p["props"] for q,p in calls if "CREATE (s:KnowledgeSource)" in q)
    assert props["meeting_mode"]=="Online" and props["meeting_source_type"]=="ManualNotes"
    assert props["meeting_at"]==view["meetingAt"] and props["media_type"]=="Text"
    result=kw.knowledge_context([dict(props,source_kind="MeetingNotes",kind="Decision",text="Use SQL",quote="Use SQL",date="2026-11-30")])
    assert "ManualNotes" in result and "Online" in result
