"""Long chats (SYNT-1208): questions from the server's chat log, 28-30 Nov.

In a new chat the assistant answered at once; deep in a chat it slowed down, timed out, answered an
earlier question again or lost the question. No model and no Neo4j here: the model is a fake that fails
the test when it is called where it must not be.
"""
import unittest
from unittest import mock

from syntrace_ai.api import ai_service
from syntrace_ai.assistant import conversation as cv
from syntrace_ai.assistant import general
from syntrace_ai.graph.query_engine import AccessContext

CTX = AccessContext("acme", ("SYNT", "SYNDATA"))


def turns(*pairs):
    return cv.authorized_references(cv.from_history(pairs), CTX)


def no_model(prompt):
    raise AssertionError("the rewrite model was called")


class StandAloneTests(unittest.TestCase):
    ALONE = [
        "Which tickets were closed in Jira with no linked commit? (Jira + GitHub)",
        "Break down the open tickets by assignee",
        "Who has the most open tickets?",
        "How many story points did we complete in this sprint?",
        "Who worked the most on the project this month?",
        "مين خلص أكتر تذاكر في Jira ومين عمل أكتر commits؟",
    ]
    FOLLOW_UPS = [
        "status", "the logs?", "original time of it?", "commits?", "any blockers?", "double check",
        "and who worked on it before?", "what about the subtasks", "طب وال comments بتاعتها؟",
        "ابعتلى الكوميتس بتاعتهم", "list the subtasks", "estimation not story point", "syntrace not syndata",
    ]

    def test_questions_that_say_everything_themselves(self):
        for question in self.ALONE:
            self.assertTrue(cv.stands_alone(question), question)

    def test_follow_ups_still_need_the_chat(self):
        for question in self.FOLLOW_UPS:
            self.assertFalse(cv.stands_alone(question), question)

    def test_a_long_chat_does_not_rewrite_a_question_that_stands_alone(self):
        chat = turns(*[(f"how many bugs in SYNDATA? {n}", "Number of open bugs in SYNDATA: 1.") for n in range(20)])
        question = "Break down the open tickets by assignee"
        self.assertEqual(cv.standalone(question, chat, complete=no_model), question)

    def test_a_follow_up_still_goes_to_the_rewrite(self):
        chat = turns(("what is the status of SYNT-1115", "SYNT-1115 is Done."))
        with mock.patch("syntrace_ai.assistant.intent.route", return_value=None):
            self.assertEqual(cv.standalone("and who worked on them?", chat, complete=lambda p: "who worked on SYNT-1115?"),
                             "who worked on SYNT-1115?")
            # a one-field follow-up gets the chat's ticket by code, no model (SYNT-1236)
            self.assertEqual(cv.standalone("the logs?", chat, complete=no_model), "the logs? (SYNT-1115)")


class SuggestionTests(unittest.TestCase):
    def test_yes_after_did_you_mean_asks_the_earlier_question_about_that_ticket(self):
        chat = turns(("مين معاه ticket synr-2635", "مفيش تذكرة بالرقم SYNR-2635. تقصد SYNT-2635؟"))
        for yes in ("yes", "Yes!", "أيوه", "اه", "aywa"):
            self.assertEqual(cv.standalone(yes, chat, complete=no_model), "مين معاه ticket SYNT-2635")

    def test_yes_in_english(self):
        chat = turns(("what is the commit of sync-911", "No ticket found with key SYNC-911. Did you mean SYNT-911?"))
        self.assertEqual(cv.standalone("yes", chat, complete=no_model), "what is the commit of SYNT-911")

    def test_yes_without_one_suggestion_is_left_alone(self):
        chat = turns(("SYNT-1 and SYNT-2?", "SYNT-1 is Done, SYNT-2 is To Do."))
        self.assertIsNone(cv.accepted_suggestion("yes", chat))


class EmbeddingCacheTests(unittest.TestCase):
    def test_old_turns_are_embedded_once(self):
        cv._VECTORS.clear()
        sent = []

        def embed(texts):
            sent.append(list(texts))
            return [[float(len(t))] for t in texts]
        with mock.patch("syntrace_ai.graph.embeddings.embed_texts", embed):
            cv._embed(["q1", "old turn"])
            cv._embed(["q2", "old turn"])
        self.assertEqual(sent, [["q1", "old turn"], ["q2"]])


class ReplyBlockTests(unittest.TestCase):
    LOGGED = ('[[JARVIS_REPLY_CONTEXT_V1]]\n'
              '[{"role":"user","label":"User","text":"martina 3lia taskat ad eh"},'
              '{"role":"user","label":"User","text":"ana zai el fol"}]\n'
              '[[/JARVIS_REPLY_CONTEXT_V1]]\n[[JARVIS_MESSAGE_V1]]\nrod')

    def test_the_web_clients_reply_block_becomes_quoted_excerpts(self):
        self.assertEqual(ai_service._reply_block(self.LOGGED),
                         ("rod", ["martina 3lia taskat ad eh", "ana zai el fol"]))

    def test_an_ordinary_question_is_unchanged(self):
        self.assertEqual(ai_service._reply_block("status of SYNT-1?"), ("status of SYNT-1?", []))

    def test_a_broken_block_keeps_the_message(self):
        self.assertEqual(ai_service._reply_block(
            "[[JARVIS_REPLY_CONTEXT_V1]]not json[[/JARVIS_REPLY_CONTEXT_V1]][[JARVIS_MESSAGE_V1]]hi"), ("hi", []))


class TypedKeyTests(unittest.TestCase):
    def test_a_key_written_with_a_space_or_together(self):
        for typed in ("the logs now of synt 1115?", "the logs now of synt1115?", "the logs now of SYNT_1115?"):
            self.assertEqual(ai_service._typed_keys(typed, ("SYNT",)), "the logs now of SYNT-1115?")

    def test_only_the_users_projects_and_not_small_numbers(self):
        self.assertEqual(ai_service._typed_keys("abc 1234 and SYNT 2 tickets", ("SYNT",)),
                         "abc 1234 and SYNT 2 tickets")
        self.assertEqual(ai_service._typed_keys("SYNT-1115 stays", ("SYNT",)), "SYNT-1115 stays")


class WordingTests(unittest.TestCase):
    def test_identity_questions_from_the_log(self):
        for question in ("do u know who am i", "u know my name", "do you know who I am?"):
            self.assertIn("Fatma", general.profile_answer(question, "Fatma Saeed"), question)

    def test_im_fine_is_not_read_as_a_sad_message(self):
        self.assertIsNotNone(general.social_reply("ana zai el fol"))
        self.assertIsNotNone(general.social_reply("أنا كويس"))
        self.assertIsNone(general.social_reply("ana zai el fol bs el sprint mt2akhar"))


if __name__ == "__main__":
    unittest.main()
