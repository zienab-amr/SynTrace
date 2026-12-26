from unittest.mock import Mock
from uuid import UUID

import pytest

from syntrace_ai.workers import traceability_worker as worker

RID, SRC, EID = (str(UUID(int=n)) for n in (1, 2, 3))
OLD = worker.Checkpoint("co", 0, "initial")
REQ = dict(projectId="p", requirementId=RID, sourceId=SRC, evidenceId=EID, sourceVersion=1)
PIN = dict(snapshotCursor=5, lifecycleRevision="initial")
SCOPE = dict(projectId="p", sourceId=SRC, requirementId=RID)


class Feed:
    def __init__(self):
        self.calls = []
        self.change = lambda path, data: None

    def get(self, path, **params):
        self.calls.append((path,params))
        assert params["companyId"] == "co"
        if path == "contract":
            data = dict(worker.CONTRACT, highWatermark=5, recordKinds=list(worker.KINDS), maxPageSize=1)
        elif path == "changes":
            assert params["take"] == 1
            first = params["after"] == 0
            cursor = 2 if first else 5
            event = dict(SCOPE, companyId="co", cursor=cursor)
            if not first:
                event["requirementId"] = None
            data = dict(items=[event],nextCursor=cursor,highWatermark=5,hasMore=first)
        elif path in ("snapshot","snapshot/records"):
            assert params["expectedLifecycleRevision"] == "initial" and params["snapshotCursor"] == 5
            off = params["offset"]
            data = dict(snapshotCursor=5,offset=off,take=1,nextOffset=None)
            if path=="snapshot":
                data.update(scope={k:params.get(k) for k in worker.SCOPE},items=[REQ.copy()])
            else:
                kind = params["kind"]
                row = REQ.copy()
                if kind.endswith("Links"):
                    row["linkId"]="opaque:"+kind
                if kind == "testCases":
                    row["testCaseId"]=RID
                if kind == "testExecutions":
                    row.update(executionId=str(UUID(int=9+off)),testCaseId=RID)
                    data["nextOffset"] = 1 if off==0 else None
                if kind == "deliveryDecisions":
                    row["decisionId"]=RID
                data.update(REQ,kind=kind,items=[row])
        elif path=="snapshot/availability":
            assert params==dict(PIN,companyId="co",projectId="p")
            data=dict(PIN,projectId="p",jira=dict(state="partial"),github=dict(state="notSynchronized"))
        else:
            assert path=="snapshot/validate" and params==dict(PIN,companyId="co")
            data=dict(PIN,valid=True)
        data.update(companyId="co",contractVersion=1,lifecycleRevision="initial")
        self.change(path,data)
        return data


@pytest.mark.parametrize("prev", [None,worker.Checkpoint("co",6,"initial"),worker.Checkpoint("co",5,"a"*32),OLD])
def test_bootstrap_and_coalesced_changes(prev):
    feed=Feed()
    sink=Mock()
    batch=worker.sync_once(feed,"co",prev,sink)
    sink.assert_called_once_with(prev,batch)
    assert batch.scopes == ([("p",SRC)] if prev==OLD else [()])
    assert batch.availability["p"]["jira"]["state"]=="partial"
    records=batch.requirements[0][1]
    assert len(records)==7 and len(records["testExecutions"])==2
    assert records["jiraLinks"][0]["linkId"]=="opaque:jiraLinks"
    assert feed.calls[-1][0]=="snapshot/validate"


def test_empty_scope_is_meaningful():
    feed=Feed()
    def empty(path,data):
        if path=="snapshot":
            data["items"]=[]
    feed.change=empty
    sink=Mock()
    batch=worker.sync_once(feed,"co",OLD,sink)
    assert batch.requirements==[] and batch.scopes==[("p",SRC)]
    sink.assert_called_once()


def test_no_change_and_wrong_company():
    feed=Feed()
    sink=Mock()
    assert worker.sync_once(feed,"co",worker.Checkpoint("co",5,"initial"),sink) is None
    with pytest.raises(worker.FeedError):
        worker.sync_once(feed,"co",worker.Checkpoint("other",5,"initial"),sink)
    sink.assert_not_called()


@pytest.mark.parametrize("path,patch",[
    ("contract",dict(contractVersion=2)),("contract",dict(recordKinds=[])),
    ("contract",dict(finalValidationRequired=False)),("contract",dict(identities={})),
    ("changes",dict(hasMore=False)),("changes",dict(nextCursor=1)),
    ("snapshot",dict(companyId="other")),("snapshot",dict(scope={})),
    ("snapshot",dict(nextOffset=0)),("snapshot",dict(lifecycleRevision="c"*32)),
    ("snapshot/records",dict(evidenceId=RID)),("snapshot/records",dict(kind="wrong")),
    ("snapshot/records",dict(snapshotCursor=6)),("snapshot/records",dict(items=[])),
    ("snapshot/availability",dict(projectId="other")),("snapshot/availability",dict(jira=None)),
    ("snapshot/validate",dict(valid=False)),("snapshot/validate",dict(snapshotCursor=4))
])
def test_never_publish_mixed_batches(path,patch):
    feed=Feed()
    def corrupt(route,data):
        if path==route:
            data.update(patch)
    feed.change=corrupt
    sink=Mock()
    with pytest.raises(worker.FeedError):
        worker.sync_once(feed,"co",OLD,sink)
    sink.assert_not_called()


@pytest.mark.parametrize("error",[worker.CursorAhead,worker.Changed])
def test_retry_once(error):
    feed=Feed()
    def conflict(path,data):
        if path=="changes":
            feed.change=lambda *args:None
            raise error
    feed.change=conflict
    sink=Mock()
    result=worker.sync_once(feed,"co",OLD,sink)
    sink.assert_called_once_with(OLD,result)
    assert result.scopes==([()] if error==worker.CursorAhead else [("p",SRC)])
    assert sum(p=="contract" for p,_ in feed.calls)==2


def test_budgets_and_sink_failure_are_not_retried():
    sink=Mock(side_effect=worker.Changed)
    for options in [dict(max_requests=4),dict(max_rows=2)]:
        with pytest.raises(worker.FeedError):
            worker.sync_once(Feed(),"co",None,sink,**options)
    sink.assert_not_called()
    with pytest.raises(worker.Changed):
        worker.sync_once(Feed(),"co",None,sink)
    sink.assert_called_once()


@pytest.mark.parametrize("status,code,error",[
    (403,"organization_suspended",worker.Suspended),(404,"",worker.MissingCompany),
    (409,"traceability_snapshot_changed",worker.Changed),(409,"traceability_lifecycle_changed",worker.Changed),
    (409,"traceability_cursor_ahead",worker.CursorAhead),(409,"traceability_snapshot_busy",worker.Changed),
    (307,"",worker.FeedError),(500,"",worker.FeedError)])
def test_transport(monkeypatch,status,code,error):
    monkeypatch.setenv("AI_API_KEY","test")
    monkeypatch.setenv("KNOWLEDGE_API_URL","http://backend:8080")
    backend=worker.Backend()
    backend.session.get=Mock(return_value=Mock(status_code=status,**{"json.return_value":{"code":code}}))
    with pytest.raises(error):
        backend.get("contract",companyId="co")
    assert backend.session.get.call_args.kwargs["allow_redirects"] is False
    assert not backend.session.trust_env
    backend.close()
