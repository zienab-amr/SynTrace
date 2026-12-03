"""Ticket follow-ups the TAWOS lab chat sent to the agent (3 Dec): each one is read from the graph by code.

"and the comments?" took 96 s and timed out, "what about MXNET-1381" after "who is assigned to it?" took
54 s, and "mxnet 1370 status?" took 24 s. No model and no Neo4j: the graph readers are fakes, and the
model fails the test if it is called.
"""
import unittest
from unittest import mock

from syntrace_ai.assistant import analytics
from syntrace_ai.assistant import answer_generator as ag
from syntrace_ai.assistant import conversation as cv
from syntrace_ai.graph import query_engine as graph
from syntrace_ai.graph.query_engine import AccessContext

CTX = AccessContext("acme", ("MXNET",))
CARD = {"key": "MXNET-1402", "status": "To Do", "assignee": "Unassigned", "url": "https://jira.test/MXNET-1402"}


def no_model(prompt):
    raise AssertionError("the model was called")


def turns(*pairs):
    return cv.authorized_references(cv.from_history(pairs), CTX)


def field_answer(question, comments=None):
    with mock.patch.object(graph, "get_workitem_card", return_value=CARD), \
            mock.patch.object(graph, "get_recent_comments", return_value=comments or {"total": 0, "latest": []}) as read, \
            mock.patch.object(ag, "_complete", no_model):
        return ag._ticket_field_answer(question, CTX), read


class CommentsTests(unittest.TestCase):
    def test_the_comments_follow_up_reaches_the_ticket_and_is_read_by_code(self):
        chat = turns(("what is the status of MXNET-1402", "MXNET-1402 is To Do in Jira."),
                     ("who is assigned to it?", "MXNET-1402 is unassigned."))
        question = cv.standalone("and the comments?", chat, complete=no_model)
        self.assertIn("MXNET-1402", question)
        comments = {"total": 7, "latest": [
            {"created": "2026-11-02T10:00:00Z", "author": "Ethan Kim", "text": "Fixed in   the\nnext build"},
            {"created": "2026-11-01T09:00:00Z", "author": None, "text": "x" * 500}]}
        result, read = field_answer(question, comments)
        read.assert_called_once_with("MXNET-1402", CTX, limit=ag.COMMENTS_SHOWN)
        self.assertEqual(result["source"], "ticket")
        self.assertIn("MXNET-1402 has 7 comments; the latest 2:", result["answer"])
        self.assertIn("- 2026-11-02 Ethan Kim: Fixed in the next build", result["answer"])
        self.assertIn("Unknown: " + "x" * ag.COMMENT_CHARS + "…", result["answer"])
        self.assertEqual(result["links"], [{"key": "MXNET-1402", "url": CARD["url"]}])

    def test_a_ticket_without_comments_says_so(self):
        for question in ("what are the comments on MXNET-1402?", "comments of MXNET-1402"):
            result, _ = field_answer(question)
            self.assertEqual(result["answer"], "MXNET-1402 has no comments.")

    def test_arabic(self):
        result, _ = field_answer("والكومنتس؟ (MXNET-1402)", {"total": 1, "latest": [
            {"created": "2026-11-02", "author": "Ethan Kim", "text": "done"}]})
        self.assertEqual(result["answer"], "على MXNET-1402 1 comment:\n- 2026-11-02 Ethan Kim: done")

    def test_a_question_about_what_the_comments_say_still_goes_to_the_planner(self):
        result, read = field_answer("which comments on MXNET-1402 mention the API?")
        self.assertIsNone(result)
        read.assert_not_called()


class StatusTests(unittest.TestCase):
    def test_short_status_questions(self):
        for question in ("MXNET-1402 status?", "MXNET-1402's status", "status of MXNET-1402",
                         "what is the current status of MXNET-1402", "حالة MXNET-1402 إيه؟"):
            result, _ = field_answer(question)
            self.assertIsNotNone(result, question)
            self.assertIn("To Do", result["answer"])

    def test_typed_key_with_a_space(self):
        from syntrace_ai.api import ai_service
        question = ai_service._typed_keys("mxnet 1402 status?", CTX.allowed_projects)
        result, _ = field_answer(question)
        self.assertEqual(result["answer"], "MXNET-1402 is To Do in Jira.")


class WhatAboutTests(unittest.TestCase):
    def test_what_about_after_a_follow_up_asks_the_follow_up_about_the_new_ticket(self):
        chat = turns(("what is the status of MXNET-1402", "MXNET-1402 is To Do in Jira."),
                     ("who is assigned to it?", "MXNET-1402 is unassigned."))
        self.assertEqual(cv.standalone("what about MXNET-1381", chat, complete=no_model),
                         "who is assigned to MXNET-1381?")
        chat = turns(("who is assigned to MXNET-1402?", "MXNET-1402 is unassigned."),
                     ("and the comments?", "MXNET-1402 has no comments."))
        question = cv.standalone("what about MXNET-1381", chat, complete=no_model)
        self.assertEqual(question, "and the comments? (MXNET-1381)")
        self.assertIsNotNone(field_answer(question)[0])

    def test_what_about_after_a_question_with_its_own_key_is_unchanged(self):
        chat = turns(("Who is assigned to MXNET-1402?", "MXNET-1402 is unassigned."))
        self.assertEqual(cv.standalone("What about MXNET-1381?", chat, complete=no_model),
                         "Who is assigned to MXNET-1381?")


class TieTests(unittest.TestCase):
    def test_a_tie_reads_as_a_list_with_each_count(self):
        plan = {"metric": "tickets", "order": "ASC", "group_by": "assignee", "overdue": False}
        result = {"total": 4, "groups": [{"name": "Alice", "count": 1}, {"name": "Dina", "count": 1},
                                         {"name": "Grace", "count": 1}, {"name": "Omar", "count": 3}],
                  "tickets": [], "any_due_date": True}
        with mock.patch.object(analytics, "_describe", return_value="open tickets in MXNET"):
            text = analytics.format_answer(plan, result, False)
        self.assertIn("Fewest: Alice, Dina and Grace (1 each).", text)


if __name__ == "__main__":
    unittest.main()
