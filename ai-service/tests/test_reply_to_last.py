"""A short reply to the assistant's own question (SYNT-1232): "yes", "no", "تمام" or a choice answers what
the assistant asked last; it is never a new message. On the server (30 Nov) "yes" after
"تقصد SYNT-2635؟" got "Great! What do you need help with today?", twice.
No model and no Neo4j: the rewrite model is a fake, the answer is recorded instead of computed.
"""
from organization_fixture import active_organization as setUpModule
import os
import unittest
from unittest import mock

from feature_auth import AuthClient
from syntrace_ai.api import ai_service
from syntrace_ai.assistant import answer_generator as ag
from syntrace_ai.assistant import conversation as cv

DID_YOU_MEAN = [{"question": "مين معاه ticket synr-2635", "answer": "مفيش تذكرة بالرقم SYNR-2635. تقصد SYNT-2635؟"}]
OFFER = [{"question": "how many open bugs in SYNT?",
          "answer": "There are 4 open bugs in SYNT.\nWant me to list them?"}]
CHOICE = [{"question": "how many open tickets?", "answer": "In which project: SYNT or SYNDATA?"}]
PLAIN = [{"question": "how many open bugs in SYNT?", "answer": "There are 4 open bugs in SYNT."}]


def no_model(prompt):
    raise AssertionError("the model was called")


class Api(unittest.TestCase):
    def ask(self, question, history, rewrite=no_model):
        self.asked = []

        def answer(q, ctx):
            self.asked.append(q)
            return {"status": "ok", "answer": "answered", "links": [], "source": "ticket"}
        with mock.patch.dict(os.environ, {"AI_API_KEY": "k"}), \
                mock.patch.object(ai_service, "_cached_answer", answer), \
                mock.patch.object(ag, "_complete", rewrite):
            return AuthClient(ai_service.app).post(
                "/ask", headers={"X-Internal-Api-Key": "k"},
                json={"question": question, "companyId": "acme", "employeeId": "e1", "conversationId": "c1",
                      "allowedProjects": ["SYNT", "SYNDATA"], "history": history}).json()


class YesTests(Api):
    def test_yes_to_did_you_mean_asks_the_earlier_question(self):
        for yes in ("yes", "Yes!", "yes please", "أيوه", "ايوه هي دي", "aywa", "ok", "تمام", "tamam", "sure"):
            self.ask(yes, DID_YOU_MEAN)
            self.assertEqual(self.asked, ["مين معاه ticket SYNT-2635"], yes)

    def test_yes_to_an_offer_is_the_offered_request(self):
        prompts = []

        def rewrite(prompt):
            prompts.append(prompt)
            return "List the open bugs in SYNT"
        reply = self.ask("yes", OFFER, rewrite)
        self.assertEqual(self.asked, ["List the open bugs in SYNT"])
        self.assertEqual(reply["answer"], "answered")
        self.assertIn("Want me to list them?", prompts[0])        # the rewrite saw what was offered
        self.assertIn("short reply", prompts[0])

    def test_tamam_to_a_question_is_not_small_talk(self):
        reply = self.ask("tamam", OFFER, lambda p: "List the open bugs in SYNT")
        self.assertNotEqual(reply["source"], "chat")
        self.assertEqual(self.asked, ["List the open bugs in SYNT"])

    def test_a_choice_is_read_with_the_question(self):
        self.ask("SYNDATA", CHOICE, lambda p: "how many open tickets in SYNDATA?")
        self.assertEqual(self.asked, ["how many open tickets in SYNDATA?"])

    def test_a_yes_that_cannot_be_tied_to_the_offer_asks_for_the_request(self):
        reply = self.ask("yes", OFFER, lambda p: None)
        self.assertEqual(reply["source"], "clarification")
        self.assertIn("full request", reply["answer"])
        self.assertEqual(self.asked, [])


class NoTests(Api):
    def test_no_to_did_you_mean_asks_for_the_right_key(self):
        reply = self.ask("لا", DID_YOU_MEAN)
        self.assertEqual(reply["answer"], "تمام، اكتبلي رقم التذكرة اللي تقصدها.")
        self.assertEqual(self.asked, [])

    def test_no_thanks_to_an_offer(self):
        reply = self.ask("no thanks", OFFER)
        self.assertEqual((reply["answer"], reply["source"]), ("OK.", "chat"))
        self.assertEqual(self.asked, [])


class NothingWasAskedTests(unittest.TestCase):
    def test_after_a_plain_answer_yes_and_no_are_not_replies(self):
        turns = cv.from_history([(h["question"], h["answer"]) for h in PLAIN])
        for text in ("yes", "no", "تمام"):
            self.assertFalse(cv.answers_last(text, turns), text)
            self.assertIsNone(cv.declined(text, turns), text)

    def test_a_question_at_the_end_is_what_counts(self):
        ask = cv.from_history([("q", "Did you mean SYNT-1?\n")])
        middle = cv.from_history([("q", "Is it done? Yes, SYNT-1 is done.")])
        self.assertTrue(cv.asked_back(ask))
        self.assertFalse(cv.asked_back(middle))
        self.assertFalse(cv.asked_back([]))

    def test_a_longer_message_is_not_a_yes(self):
        turns = cv.from_history([(h["question"], h["answer"]) for h in OFFER])
        self.assertFalse(cv.answers_last("yes and also show the bugs in SYNDATA", turns))


class OwnerWordingTests(unittest.TestCase):
    """"yes" turns into "مين معاه ticket MXNET-1402": read from the graph, not the agent (the lab timed out on it)."""

    def test_who_has_a_ticket_is_read_by_code(self):
        from syntrace_ai.graph import query_engine as graph
        from syntrace_ai.graph.query_engine import AccessContext
        card = {"key": "SYNT-2635", "status": "To Do", "assignee": "Sara", "url": None}
        ctx = AccessContext("acme", ("SYNT",))
        for question in ("مين معاه ticket SYNT-2635", "مين ماسك تذكرة SYNT-2635؟", "who has SYNT-2635?",
                         "who owns the ticket SYNT-2635", "Who's assigned to SYNT-2635"):
            with mock.patch.object(graph, "get_workitem_card", return_value=card), \
                    mock.patch.object(ag, "_complete", no_model):
                result = ag._ticket_field_answer(question, ctx)
            self.assertIsNotNone(result, question)
            self.assertIn("Sara", result["answer"])


class HistoryTests(unittest.TestCase):
    """The history still keeps no answer body: only the visible keys and the question it ended with."""

    def test_only_the_closing_question_is_kept_and_hidden_keys_stay_hidden(self):
        from syntrace_ai.graph.query_engine import AccessContext
        turns = cv.from_history([("q", "SYNT-1 is blocked by SECRET-9, budget 40k.\n"
                                       "It is late. Want me to compare SYNT-1 with SECRET-9?")])
        (_, _, answer, keys), = cv.authorized_references(turns, AccessContext("acme", ("SYNT",)))
        self.assertEqual(answer, "SYNT-1\nWant me to compare SYNT-1 with [unavailable ticket]?")
        self.assertNotIn("40k", answer)
        self.assertEqual(keys, ["SYNT-1"])

    def test_an_answer_that_asks_nothing_keeps_only_its_keys(self):
        from syntrace_ai.graph.query_engine import AccessContext
        turns = cv.from_history([("q", "SYNT-1 is done. Who closed it? Sara.")])
        self.assertEqual(cv.authorized_references(turns, AccessContext("acme", ("SYNT",)))[0][2], "SYNT-1")


if __name__ == "__main__":
    unittest.main()
