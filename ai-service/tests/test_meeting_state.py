from unittest import TestCase
from unittest.mock import Mock, patch

from syntrace_ai.assistant import answer_generator, llm_client
from syntrace_ai.meetings.live_cues import evidence_checks, proposed_duration
from syntrace_ai.meetings.live_state import Ledger


class MeetingStateTests(TestCase):
    question = dict(uid="billing:3", type="open_question", text="Who reviews supplier invoices?")

    def observe(self, text, line=41):
        state = Ledger({})
        state.observe({"Q1": self.question}, [text], 41, [{"ref": "Q1", "line": line}])
        return Ledger({"resolutions": state.dump()})

    def test_verified_answer_only_applies_to_its_room_and_question(self):
        state = self.observe("CFO: Finance reviews supplier invoices.")
        other = dict(self.question, uid="billing:7")
        self.assertEqual(state.questions([other, self.question], []), [other])
        self.assertEqual(Ledger({}).questions([self.question], []), [self.question])
        self.assertEqual(state.closed["billing:3"]["line"], 41)
        self.assertEqual(state.questions([self.question], ["CFO: Reopen the supplier invoices review."]),
                         [self.question])

    def test_invalid_resolution_does_not_hide_a_question(self):
        for text, line in [("Client: What about supplier invoices?", 41),
                           ("PM: Finance reviews supplier invoices.", 42),
                           ("QA: Revert the changes to account recovery.", 41)]:
            with self.subTest(text=text):
                self.assertFalse(self.observe(text, line).closed)

    def test_no_named_entity_transfer_between_unrelated_topics(self):
        lines = ["PM: Bristol has a new office.", "QA: No changes.", "Dev: The build is delayed."]
        card = dict(kind="risk", quote="The build is delayed.", lines=[3],
                    text="Check the Bristol rollout.")
        self.assertFalse(Ledger({}).keep(card, lines, 1))
        self.assertTrue(Ledger({}).keep(dict(card, text="Review the build delay."), lines, 1))

    def test_veto_and_current_approval(self):
        lines = ["PM: Publish all personal records.", "Client: Cancel that request."]
        card = dict(kind="risk", quote=lines[0], lines=[1], text="Review privacy risks.")
        self.assertFalse(Ledger({}).keep(card, lines, 1))
        self.assertFalse(Ledger({}).keep(dict(card, kind="unverified", quote="I approve the layout."), lines, 1))
        self.assertTrue(Ledger({}).keep(dict(card, kind="unverified", quote="I approved it yesterday."), lines, 1))

    def test_quantity_guards(self):
        old = "Premium account trial period is 10 days."
        self.assertTrue(proposed_duration("Set premium account trial period to 20 days.", old))
        for text in ["Set premium account trial period to 10 days.",
                     "Set premium account trial period to 20 weeks.",
                     "Change delivery deadline to 20 days.",
                     "Change premium account trial period to 20 days if approved."]:
            self.assertFalse(proposed_duration(text, old))

    def test_no_duplicate_delivery_or_negative_claim(self):
        quote = "We already shipped the new portal."
        self.assertEqual(evidence_checks([quote], {}, [dict(kind="unverified", quote=quote)]), [])
        self.assertEqual(evidence_checks(["We have not already shipped it."], {}, []), [])

    def test_json_enforced_for_supported_extraction(self):
        client = Mock()
        client.chat.completions.create.return_value.choices = [Mock(message=Mock(content='{"items":[]}'))]
        with patch.object(answer_generator, "client_for", return_value=(client, "openai/gpt-oss-120b")), \
                patch.object(answer_generator, "count_tokens"):
            llm_client._groq("openai/gpt-oss-120b", "extract", 0, extraction=True)
            self.assertEqual(client.chat.completions.create.call_args.kwargs["response_format"],
                             {"type": "json_object"})
            llm_client._groq("openai/gpt-oss-120b", "session", 0)
            self.assertNotIn("response_format", client.chat.completions.create.call_args.kwargs)

    def test_sentence_starters_are_not_foreign_names(self):
        lines = ["Design: This is a demo.", "Client: Extend file access to nine weeks."]
        card = dict(kind="conflict", quote=lines[1], lines=[2],
                    text="Earlier policy allowed six weeks. This meeting requested nine.")
        self.assertTrue(Ledger({}).keep(card, lines, 1))
