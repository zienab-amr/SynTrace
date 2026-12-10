"""Sprint 5 AI gateway contracts. Neo4j scenarios use unique test tenants."""
import json
import os
import threading
import uuid
from concurrent.futures import ThreadPoolExecutor
import unittest
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient
from syntrace_ai import lifecycle
from syntrace_ai.api import ai_service as api
from syntrace_ai.assistant import answer_generator, streaming
from syntrace_ai.graph import read_api
from syntrace_ai.graph.query_engine import get_driver


class GatewayTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch.dict(os.environ, {"AI_API_KEY": "contract-test"}))
        self.client = TestClient(api.app)
        self.headers = {"X-Internal-Api-Key": "contract-test", "X-Correlation-Id": uuid.uuid4().hex}
        self.body = {"companyId": "test", "employeeId": "employee", "question": "hello", "history": [],
                     "featureAuthorization": {"contractVersion": 1, "authorizationRevision": "r",
                                              "effectivePermissions": ["Assistant.Use"], "sourceScopes": {}}}

    def test_sse_envelope(self):
        with patch.object(lifecycle, "revision", return_value="initial"):
            response = self.client.post("/ask/stream", headers=self.headers, json=self.body)
        self.assertEqual(response.status_code, 200)
        frames = [frame.splitlines() for frame in response.text.strip().split("\n\n")]
        self.assertEqual(frames[0][0], "event: started")
        self.assertEqual(frames[-1][0], "event: completed")
        payloads = [json.loads(frame[1][6:]) for frame in frames]
        self.assertTrue(all(p["correlationId"] == self.headers["X-Correlation-Id"] for p in payloads))
        self.assertEqual(payloads[-1]["answer"], "".join(p["text"] for p in payloads[1:-1]))

    def test_suspended_company_and_missing_feature_authorization(self):
        with patch.object(lifecycle, "revision", side_effect=lifecycle.Inactive("suspended")):
            self.assertEqual(self.client.post("/ask/stream", headers=self.headers, json=self.body).status_code, 403)
        self.body.pop("featureAuthorization")
        self.assertEqual(self.client.post("/ask/stream", headers=self.headers, json=self.body).status_code, 403)

    def test_stop_generation_prevents_completion(self):
        entered, release = threading.Event(), threading.Event()

        def answer(*args, **kwargs):
            entered.set()
            if not release.wait(5):
                raise TimeoutError("cancel request did not arrive")
            return api.AskResponse(status="ok", answer="old", links=[], correlation_id=self.headers["X-Correlation-Id"])

        with patch.object(lifecycle, "revision", return_value="initial"), patch.object(api, "_answer", answer):
            with ThreadPoolExecutor(max_workers=1) as executor:
                result = executor.submit(self.client.post, "/ask/stream", headers=self.headers, json=self.body)
                try:
                    self.assertTrue(entered.wait(5))
                    response = self.client.delete("/ask/" + self.headers["X-Correlation-Id"], headers=self.headers)
                    self.assertEqual(response.status_code, 204)
                finally:
                    release.set()
                frames = result.result(timeout=10).text
        self.assertIn("event: cancelled", frames)
        self.assertNotIn("event: completed", frames)
        self.assertNotIn("event: delta", frames)

    def test_change_during_operation_prevents_return(self):
        with patch.object(lifecycle, "revision", side_effect=["before", "after"]):
            with self.assertRaises(lifecycle.Inactive), lifecycle.operation("test"):
                pass

    def test_provider_delta_is_emitted_before_next_chunk(self):
        parts = []
        def chunks():
            for content in ("First. ", "Second."):
                yield SimpleNamespace(choices=[SimpleNamespace(delta=SimpleNamespace(content=content))])
                self.assertTrue(parts)
        client = MagicMock()
        client.chat.completions.create.return_value.__enter__.return_value = chunks()
        with patch.object(answer_generator, "routes", return_value=["test"]), \
             patch.object(answer_generator, "pick_ready_route", return_value="test"), \
             patch.object(answer_generator, "client_for", return_value=(client, "test")):
            token = streaming.sink.set(parts.append)
            try:
                self.assertEqual(streaming.generate([], lambda text: None), "First. Second.")
            finally:
                streaming.sink.reset(token)
        self.assertTrue(client.chat.completions.create.call_args.kwargs["stream"])


@unittest.skipUnless(os.getenv("NEO4J_INTEGRATION") == "1", "requires Neo4j")
class GraphReadTests(unittest.TestCase):
    def test_scope_search_and_root_traversal(self):
        tenant = "test-graph-" + uuid.uuid4().hex
        scope = dict(companyId=tenant, employeeId="emp", permissionRevision="1", projectIds=["p"],
                     jiraConnectionId="c", jiraCloudId="s", jiraProjectKeys=["YES"], gitHubActivityBindingIds=["b"],
                     gitHubCodeBindingIds=[], documentationProjectIds=["p"], requirementsProjectIds=[],
                     meetingProjectIds=[], knowledgePublicationRevision=0)
        def read(**params):
            return read_api.read(read_api.GraphRequest(contractVersion=1, scopeRevision="r", scope=scope,
                                                       limit=20, depth=2, **params))
        with get_driver().session() as session:
            try:
                session.run("CREATE (p:Project {tenant_id:$t,jira_site_id:'s',key:'YES',uid:$t+'-p'}), "
                            "(w:WorkItem {tenant_id:$t,jira_site_id:'s',project_key:'YES',key:'YES-1',"
                            "uid:$t+'-w',summary:'Visible'}), (w)-[:BELONGS_TO]->(p), "
                            "(:WorkItem {tenant_id:$t,jira_site_id:'s',project_key:'NO',key:'NO-1',uid:$t+'-h'}), "
                            "(:CodeFile {tenant_id:$t,syntrace_project_id:'p',binding_id:'b',path:'hidden',uid:$t+'-f'})",
                            t=tenant).consume()
                self.assertEqual({n["id"] for n in read()["nodes"]}, {"project:p", tenant+"-w", tenant+"-p"})
                self.assertEqual([n["id"] for n in read(search="Visible")["nodes"]], [tenant+"-w"])
                self.assertEqual(read(rootNodeId=tenant+"-w")["edges"],
                                 [{"sourceId": tenant+"-w", "targetId": tenant+"-p", "type": "belongs_to"}])
                scope["projectIds"] = []
                self.assertEqual(read()["nodes"], [])
            finally:
                session.run("MATCH (n {tenant_id:$t}) DETACH DELETE n", t=tenant).consume()
