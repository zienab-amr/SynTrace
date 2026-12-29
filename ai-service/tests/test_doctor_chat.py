"""The doctor's chat on the server (30 Nov), SYNT-1236: short follow-ups about the ticket a chat is on are
read from the graph by code. In the lab replay "the logs?" timed out (84 s), "status of the ticket?" asked
"which ticket?", "list the subtasks" answered "I'd need to retrieve ... via get_ticket", and "original
time?" or "double check" took 47-52 s. No model and no Neo4j: the graph readers are fakes.
"""
import unittest
from unittest import mock

from syntrace_ai.assistant import answer_generator as ag
from syntrace_ai.assistant import conversation as cv
from syntrace_ai.assistant import graph_agent
from syntrace_ai.graph import query_engine as graph
from syntrace_ai.graph.query_engine import AccessContext

CTX = AccessContext("acme", ("MXNET",))
CARD = {"key": "MXNET-1402", "status": "In Progress", "assignee": "Unassigned", "url": "https://jira.test/MXNET-1402"}


def no_model(prompt):
    raise AssertionError("the model was called")


def chat(*pairs):
    return cv.authorized_references(cv.from_history(pairs), CTX)


DOCTOR = chat(("what is the status of mxnet-1402", "MXNET-1402 is To Do in Jira."),
              ("original time?", "There's no original estimate recorded for MXNET-1402."))


class FollowUpTests(unittest.TestCase):
    def test_one_field_follow_ups_get_the_chats_ticket_without_the_model(self):
        for question in ("the logs?", "original time?", "list the subtasks", "any blockers?", "status of the ticket?",
                         "estimation?", "work logs now?", "اللوجز؟", "السب تاسكس"):
            self.assertEqual(cv.standalone(question, DOCTOR, complete=no_model), f"{question} (MXNET-1402)", question)

    def test_status_follow_up_is_a_standalone_lookup_without_the_model(self):
        self.assertEqual(cv.standalone("status", DOCTOR, complete=no_model),
                         "What is the status of MXNET-1402?")

    def test_double_check_asks_the_last_question_again(self):
        self.assertEqual(cv.standalone("double check", DOCTOR, complete=no_model), "original time? (MXNET-1402)")
        self.assertEqual(cv.standalone("اتأكد تاني", DOCTOR, complete=no_model), "original time? (MXNET-1402)")

    def test_the_ticket_is_found_a_few_turns_back(self):
        turns = chat(("what is the status of MXNET-1402", "MXNET-1402 is To Do."),
                     ("list the subtasks", "MXNET-1500 and MXNET-1501 are its subtasks."))
        self.assertEqual(cv.chat_ticket(turns), "MXNET-1402")

    def test_left_to_the_rewrite(self):
        self.assertFalse(cv.field_followup("who is assigned to it?"))                       # a pronoun
        self.assertFalse(cv.field_followup("what is the status of MXNET-1"))               # names a ticket
        self.assertFalse(cv.field_followup("which tickets in MXNET have the most comments"))   # long
        self.assertIsNone(cv.chat_ticket(chat(("how many open bugs?", "MXNET-1 and MXNET-2."))))


def answer(question, everything=None, logs=(), children=None, rels=()):
    with mock.patch.object(graph, "get_workitem_card", return_value=CARD), \
            mock.patch.object(graph, "get_everything", return_value={"fields": everything or {}}), \
            mock.patch.object(graph, "get_worklogs", return_value=list(logs)), \
            mock.patch.object(graph, "get_children", return_value=children), \
            mock.patch.object(graph, "get_all_relations", return_value=list(rels)), \
            mock.patch.object(ag, "_complete", no_model):
        return ag._ticket_field_answer(question, CTX)


class FieldAnswerTests(unittest.TestCase):
    def test_logs(self):
        result = answer("the logs? (MXNET-1402)", {"original_estimate_seconds": 28800},
                        logs=[{"author": "Ethan Kim", "seconds": 10800, "entries": 1}])
        self.assertEqual(result["answer"], "MXNET-1402: 3h logged:\n- Ethan Kim: 3h (1 entry)\nOriginal estimate 8h.")
        self.assertEqual(answer("MXNET-1402\nwhat is the working log")["answer"],
                         "No time is logged on MXNET-1402. No original time estimate.")

    def test_estimate(self):
        result = answer("original time? (MXNET-1402)", {"original_estimate_seconds": 28800,
                                                        "remaining_estimate_seconds": 3600, "Story Points": 5})
        self.assertEqual(result["answer"], "MXNET-1402: Original estimate 8h, 1h remaining, 5 story points.")

    def test_subtasks(self):
        self.assertEqual(answer("list the subtasks (MXNET-1402)")["answer"], "MXNET-1402 has no subtasks.")
        kids = {"total": 1, "more": 0, "items": [{"key": "MXNET-1500", "summary": "docs", "status": "Done",
                                                  "assignee": "Sara", "url": None}]}
        self.assertIn("- MXNET-1500: docs (Done, Sara)", answer("list the subtasks (MXNET-1402)", children=kids)["answer"])

    def test_links(self):
        self.assertIn("nothing is recorded as blocking it", answer("any blockers? (MXNET-1402)")["answer"])
        rels = [{"key": "MXNET-9", "status": "Open", "url": None, "relation": "BLOCKS", "outgoing": False}]
        self.assertIn("- MXNET-9 (Open) blocks MXNET-1402", answer("any blockers? (MXNET-1402)", rels=rels)["answer"])

    def test_status_of_the_ticket(self):
        for question in ("status of the ticket? (MXNET-1402)", "what is the status of ticket MXNET-1402", "status (MXNET-1402)"):
            self.assertEqual(answer(question)["answer"], "MXNET-1402 is In Progress in Jira.", question)

    def test_questions_with_more_in_them_go_to_the_planner(self):
        for question in ("who logged the most hours on MXNET-1402?", "open subtasks of MXNET-1402",
                         "compare the estimate of MXNET-1402 with its commits", "when did MXNET-1402 get blocked?"):
            self.assertIsNone(answer(question), question)


class AccessTests(unittest.TestCase):
    """The short answers read only what the asker may read; the graph queries are scoped by ctx as before."""

    def test_a_ticket_outside_the_jira_scope_is_not_answered(self):
        with mock.patch.object(graph, "get_workitem_card", return_value=None) as card, \
                mock.patch.object(graph, "get_worklogs", side_effect=AssertionError("read")):
            self.assertIsNone(ag._ticket_field_answer("the logs? (MXNET-1402)", AccessContext("acme", ("OTHER",))))
        self.assertEqual(card.call_args.args[1].allowed_projects, ("OTHER",))   # the asker's scope was used

    def test_without_jira_read_nothing_is_read(self):
        from syntrace_ai.api import ai_service
        from feature_auth import ALL_GRANTS
        request = ai_service.AskRequest.model_validate({
            "question": "q", "companyId": "acme", "employeeId": "e1",
            "featureAuthorization": {"contractVersion": 1, "authorizationRevision": "r",
                                     "effectivePermissions": [g for g in ALL_GRANTS if g != "Jira.Read"],
                                     "sourceScopes": {"jiraProjectKeys": ["MXNET"]}}})
        ctx = ai_service._ask_context(request)
        self.assertEqual(ctx.allowed_projects, ())
        with mock.patch.object(graph, "run_query", return_value=[]) as query:
            self.assertIsNone(ag._ticket_field_answer("the logs? (MXNET-1402)", ctx))
        for call in query.call_args_list:
            self.assertEqual(call.kwargs["allowed"], [])

    def test_a_link_to_a_hidden_project_is_left_out(self):
        rels = [{"key": "SECRET-9", "status": "Restricted", "url": None, "relation": "BLOCKS", "outgoing": False,
                 "restricted": True},
                {"key": "MXNET-9", "status": "Open", "url": None, "relation": "BLOCKS", "outgoing": False}]
        text = answer("any blockers? (MXNET-1402)", rels=rels)["answer"]
        self.assertNotIn("SECRET", text)
        self.assertIn("MXNET-9", text)

    def test_the_chats_ticket_comes_only_from_visible_keys(self):
        turns = cv.authorized_references(cv.from_history([("status of SECRET-1", "SECRET-1 is Done.")]), CTX)
        self.assertIsNone(cv.chat_ticket(turns))
        self.assertEqual(cv.standalone("double check", turns, complete=no_model), "status of [unavailable ticket]")


class AgentWordingTests(unittest.TestCase):
    def test_the_final_answer_never_names_a_tool(self):
        self.assertIn("never name a tool", graph_agent.FINAL_NUDGE)


if __name__ == "__main__":
    unittest.main()
