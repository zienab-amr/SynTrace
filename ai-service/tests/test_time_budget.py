"""Long questions within the time (SYNT-1222): the lab's "summarize APIKIT" took 47 s, then 102 s and ran
out of time with no answer at all.

- A project overview is written by code from one graph query, with no model call.
- With little time left the agent answers from the tool results it has instead of calling another tool.
- When the time still runs out, the tickets the agent had found are the answer, not "needs more time".
No model and no Neo4j: the graph readers and the model are fakes.
"""
from organization_fixture import active_organization as setUpModule
import os
import unittest
import uuid
from types import SimpleNamespace as N
from unittest import mock

from feature_auth import AuthClient
from syntrace_ai.api import ai_service
from syntrace_ai.assistant import answer_generator as ag
from syntrace_ai.assistant import cancel
from syntrace_ai.assistant import graph_agent
from syntrace_ai.graph import query_engine as graph
from syntrace_ai.graph.query_engine import AccessContext

CTX = AccessContext("acme", ("APIKIT", "MXNET"))


def ticket(key, status, kind, who, category="new", updated="2026-11-01"):
    return {"key": key, "summary": f"{key} summary", "status": status, "category": category, "type": kind,
            "updated": updated, "assignee": who, "url": f"https://jira.test/{key}"}


TICKETS = [ticket("APIKIT-1", "New", "Bug", "Unassigned", updated="2026-11-05"),
           ticket("APIKIT-2", "New", "Story", "Ethan Kim", updated="2026-11-09"),
           ticket("APIKIT-3", "Open", "Bug", "Unassigned"),
           ticket("APIKIT-4", "Done", "Story", "Ethan Kim", category="done", updated="2026-11-20")]


def no_model(*args, **kwargs):
    raise AssertionError("the model was called")


def overview(question, tickets=TICKETS):
    with mock.patch.object(graph, "project_tickets", return_value=tickets) as read, \
            mock.patch.object(ag, "_complete", no_model):
        return ag._project_overview(question, CTX), read


class OverviewTests(unittest.TestCase):
    def test_summarize_a_project_is_written_by_code(self):
        result, read = overview("summarize APIKIT")
        read.assert_called_once_with("APIKIT", CTX)
        text = result["answer"]
        self.assertIn("APIKIT: 3 open of 4 tickets.", text)
        self.assertIn("Open by status: New 2, Open 1.", text)
        self.assertIn("By type: Bug 2, Story 1.", text)
        self.assertIn("By assignee: Unassigned 2, Ethan Kim 1.", text)
        self.assertIn("Open bugs: APIKIT-1, APIKIT-3.", text)
        self.assertLess(text.index("- APIKIT-2:"), text.index("- APIKIT-1:"))   # latest change first
        self.assertNotIn("APIKIT-4", text)                                       # done
        self.assertEqual(result["links"][0], {"key": "APIKIT-2", "url": "https://jira.test/APIKIT-2"})

    def test_other_wordings_and_arabic(self):
        for question in ("give me an overview of the APIKIT project", "Summary of apikit?", "how is APIKIT doing",
                         "what's the status of APIKIT"):
            self.assertIsNotNone(overview(question)[0], question)
        result, _ = overview("لخصلي APIKIT")
        self.assertIn("APIKIT: 3 تذكرة مفتوحة من 4.", result["answer"])

    def test_not_a_project_overview(self):
        for question in ("summarize APIKIT-12", "summarize the sprint", "summarize OTHER",
                         "summarize the open bugs in APIKIT"):
            result, read = overview(question)
            self.assertIsNone(result, question)

    def test_everything_done(self):
        result, _ = overview("summarize APIKIT", [TICKETS[3]])
        self.assertEqual(result["answer"], "APIKIT: 0 open of 1 tickets.\nEvery ticket is done.")

    def test_it_is_answered_before_the_planner(self):
        with mock.patch.object(graph, "project_tickets", return_value=TICKETS), \
                mock.patch.object(ag, "_complete", no_model), \
                mock.patch.object(ag, "answer_key_question", no_model):
            result = ag.generate_answer_result("summarize APIKIT", CTX)
        self.assertEqual(result["source"], "graph_query")


def tool_call(name="find_tickets", arguments='{"project": "APIKIT"}'):
    return N(content="", tool_calls=[N(id="c1", function=N(name=name, arguments=arguments))])


class AgentTimeTests(unittest.TestCase):
    def setUp(self):
        self.token = cancel.start("corr-time", 70)

    def tearDown(self):
        cancel.finish(self.token)

    def run_agent(self, replies, left):
        finals = []

        def ask(messages, last_step):
            finals.append(last_step)
            reply = replies.pop(0)
            if isinstance(reply, BaseException):
                raise reply
            return reply

        def tool(walk, call):
            walk._saw("APIKIT-2", "https://jira.test/APIKIT-2")
            return "APIKIT-2 New Story Ethan Kim"
        with mock.patch.object(graph_agent, "_ask", ask), \
                mock.patch.object(graph_agent.Walk, "run", tool), \
                mock.patch.object(cancel, "left", return_value=left):
            return graph_agent.answer("which tickets in APIKIT need attention?", CTX), finals

    def test_with_time_left_the_agent_may_call_more_tools(self):
        _, finals = self.run_agent([tool_call(), tool_call(), N(content="APIKIT-2 needs attention.", tool_calls=None)], 60)
        self.assertEqual(finals, [False, False, False])

    def test_short_on_time_after_a_tool_it_answers_now(self):
        result, finals = self.run_agent([tool_call(), N(content="APIKIT-2 needs attention.", tool_calls=None)], 10)
        self.assertEqual(finals, [False, True])    # the first step still chooses a tool
        self.assertEqual(result["answer"], "APIKIT-2 needs attention.")

    def test_time_up_offers_the_tickets_found_so_far(self):
        lines = [{"key": "APIKIT-2", "summary": "Fix the  login", "status": "New", "assignee": "Ethan Kim",
                  "url": "https://jira.test/APIKIT-2"}]
        with mock.patch.object(graph_agent, "ticket_lines", return_value=lines) as read:
            with self.assertRaises(cancel.TimeUp):
                self.run_agent([tool_call(), cancel.TimeUp()], 60)
        read.assert_called_once_with(["APIKIT-2"], CTX)
        found = cancel.partial()
        self.assertEqual(found["source"], "partial")
        self.assertIn("I ran out of time", found["answer"])
        self.assertIn("- APIKIT-2: Fix the login (New, Ethan Kim)", found["answer"])
        self.assertEqual(found["links"], [{"key": "APIKIT-2", "url": "https://jira.test/APIKIT-2"}])

    def test_time_up_before_any_ticket_offers_nothing(self):
        with self.assertRaises(cancel.TimeUp):
            self.run_agent([cancel.TimeUp()], 60)
        self.assertIsNone(cancel.partial())


class ApiTimeUpTests(unittest.TestCase):
    def ask(self, answer):
        with mock.patch.dict(os.environ, {"AI_API_KEY": "k"}), \
                mock.patch.object(ai_service, "_cached_answer", answer):
            return AuthClient(ai_service.app).post(
                "/ask", headers={"X-Internal-Api-Key": "k"},
                json={"question": "which tickets in APIKIT need attention?", "companyId": "acme",
                      "employeeId": "e1", "allowedProjects": ["APIKIT"]}).json()

    def test_the_partial_answer_is_returned(self):
        def answer(question, ctx):
            cancel.offer_partial({"status": "ok", "answer": "I ran out of time ... APIKIT-2", "source": "partial",
                                  "links": [{"key": "APIKIT-2", "url": "https://jira.test/APIKIT-2"}]})
            raise cancel.TimeUp()
        reply = self.ask(answer)
        self.assertEqual((reply["status"], reply["source"]), ("ok", "partial"))
        self.assertIn("APIKIT-2", reply["answer"])

    def test_without_a_partial_answer_the_time_up_message_stays(self):
        def answer(question, ctx):
            raise cancel.TimeUp()
        reply = self.ask(answer)
        self.assertEqual((reply["status"], reply["answer"]), ("no_results", ai_service.TIME_UP_EN))

    def test_a_partial_answer_never_leaks_into_the_next_question(self):
        def answer(question, ctx):
            cancel.offer_partial({"status": "ok", "answer": "old", "source": "partial", "links": []})
            raise cancel.TimeUp()
        self.ask(answer)

        def later(question, ctx):
            raise cancel.TimeUp()
        self.assertEqual(self.ask(later)["answer"], ai_service.TIME_UP_EN)


READY = os.getenv("NEO4J_INTEGRATION") == "1" and bool(os.getenv("NEO4J_URI"))


@unittest.skipUnless(READY, "requires NEO4J_INTEGRATION=1 and an available Neo4j database")
class Neo4jTests(unittest.TestCase):
    """The two new queries on a real graph, inside one transaction that is rolled back."""

    def setUp(self):
        from neo4j import GraphDatabase
        self.driver = GraphDatabase.driver(os.getenv("NEO4J_URI"),
                                           auth=(os.getenv("NEO4J_USER"), os.getenv("NEO4J_PASSWORD")))
        self.session = self.driver.session()
        self.tx = self.session.begin_transaction()
        self.tenant = "budget-" + uuid.uuid4().hex
        self.tx.run("""
            CREATE (a:Person {uid: $t + ':p', tenant_id: $t, displayName: 'Ethan Kim'})
            CREATE (:WorkItem {uid: $t + ':1', tenant_id: $t, key: 'APIKIT-1', project_key: 'APIKIT',
                               summary: 'one', status: 'New', statusCategory: 'new', issuetype: 'Bug'})
            CREATE (w:WorkItem {uid: $t + ':2', tenant_id: $t, key: 'APIKIT-2', project_key: 'APIKIT',
                               summary: 'two', status: 'Done', statusCategory: 'done', issuetype: 'Story'})
            CREATE (w)-[:ASSIGNED_TO]->(a)
            CREATE (:WorkItem {uid: $t + ':3', tenant_id: $t, key: 'HIDDEN-1', project_key: 'HIDDEN',
                               summary: 'hidden', status: 'New'})""", t=self.tenant)
        self.ctx = AccessContext(self.tenant, ("APIKIT",))
        self.patch = mock.patch.object(graph, "run_query", lambda query, **params: list(self.tx.run(query, **params)))
        self.patch.start()

    def tearDown(self):
        self.patch.stop()
        self.tx.rollback()
        self.tx.close()
        self.session.close()
        self.driver.close()

    def test_project_tickets(self):
        rows = sorted(graph.project_tickets("apikit", self.ctx), key=lambda r: r["key"])
        self.assertEqual([(r["key"], r["category"], r["type"], r["assignee"]) for r in rows],
                         [("APIKIT-1", "new", "Bug", "Unassigned"), ("APIKIT-2", "done", "Story", "Ethan Kim")])
        self.assertEqual(graph.project_tickets("HIDDEN", self.ctx), [])

    def test_ticket_lines_keep_the_order_and_the_scope(self):
        rows = graph.ticket_lines(["apikit-2", "HIDDEN-1", "APIKIT-1"], self.ctx)
        self.assertEqual([(r["key"], r["assignee"]) for r in rows], [("APIKIT-2", "Ethan Kim"), ("APIKIT-1", "Unassigned")])


if __name__ == "__main__":
    unittest.main()
