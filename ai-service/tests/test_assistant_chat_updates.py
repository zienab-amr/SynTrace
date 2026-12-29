from organization_fixture import active_organization as setUpModule
from feature_auth import AuthClient
import unittest
from unittest.mock import patch

from syntrace_ai.assistant import answer_generator as agent
from syntrace_ai.graph.query_engine import AccessContext

import os
from fastapi.testclient import TestClient
from syntrace_ai.api import ai_service


class Recorder:
    def __init__(self):
        self.asked = []
        self.prompts = []

    def complete(self, prompt):
        self.prompts.append(prompt)
        return None

    def answer(self, question, context):
        self.asked.append(question)
        return {"status": "ok", "answer": "stub", "links": []}


class ChatContractTests(unittest.TestCase):
    def setUp(self):
        self.client = AuthClient(ai_service.app)

    def test_standalone_social_messages_do_not_need_workspace_services(self):
        for question in ("hii", "how are you?", "صباح الخير", "ezayak", "thanks"):
            recorder = Recorder()
            result = self.ask(recorder, {"question": question}).json()
            self.assertEqual(result["source"], "chat")
            self.assertTrue(result["answer"])
            self.assertFalse(recorder.asked or recorder.prompts)

    def test_definition_does_not_consume_a_project_question(self):
        recorder = Recorder()
        reply = self.ask(recorder, {"question": "Explain what a blocker is in one sentence."}).json()
        self.assertEqual(reply["source"], "general")
        self.assertIn("stops work", reply["answer"])
        self.assertFalse(recorder.asked)
        self.ask(recorder, {"question": "What is a blocker in SYNT-12?", "history": []})
        self.assertTrue(recorder.asked)

    def test_draft_preserves_supplied_ticket_and_never_searches_or_sends(self):
        from syntrace_ai.assistant import general
        q = "Write an email to the client that ABC-12 will be two days late"
        self.assertTrue(general.supplied_writing_request(q))
        self.assertFalse(general.supplied_writing_request("Write a message to the team summarizing the sprint"))
        with patch.object(agent, "_complete", return_value="ABC-99 will be two days late"):
            self.assertIsNone(general.write_from_message(q))

    def test_status_and_latest_commit_read_both_scoped_sources(self):
        from syntrace_ai.graph import query_engine as graph
        from syntrace_ai.github import github_graph
        ctx = graph.AccessContext(
            "test", ("ABC",),
            syntrace_projects=("p1",),
            allowed_github_binding_ids=("b1",),
        )
        card = {"key": "ABC-12", "status": "In Progress", "url": "https://example.test/ABC-12"}
        commit = {"sha": "abc1234", "date": "2026-11-01", "url": "https://example.test/abc1234"}
        with patch.object(graph, "get_workitem_card", return_value=card), \
             patch.object(github_graph, "activity", return_value={"commits": [commit]}) as activity:
            result = agent._ticket_field_answer("What is the Jira status of ABC-12 and what was its last commit?", ctx)
        activity.assert_called_once_with(ctx, graph.run_query, key="ABC-12", kind="commit", limit=1)
        self.assertIn("In Progress", result["answer"])
        self.assertIn("abc1234", result["answer"])
        self.assertEqual(len(result["links"]), 2)

    def test_ticket_change_preserves_question(self):
        from syntrace_ai.assistant import conversation
        turns = conversation.from_history([("Who is assigned to ABC-12?", "ABC-12 is assigned to Sara.")])
        self.assertEqual(conversation.standalone("What about ABC-13?", turns), "Who is assigned to ABC-13?")
        self.assertIn("ABC-12", conversation.standalone("And what is its status now?", turns))

    def test_personal_ticket_request_after_greeting_needs_identity(self):
        result = self.ask(Recorder(), {"question": "Hi, which tickets are assigned to me?"}).json()
        self.assertEqual(result["source"], "clarification")
        self.assertIn("Jira identity", result["answer"])

    def ask(self, recorder, data):
        with patch.dict(os.environ, {"AI_API_KEY": "test-key"}), \
             patch.object(ai_service, "_cached_answer", recorder.answer), \
             patch.object(agent, "_complete", recorder.complete):
            return self.client.post("/ask", json={
                "companyId": "test", "employeeId": "test",
                "allowedProjects": ["SYNTECH", "SYNT"], **data,
            }, headers={"X-Internal-Api-Key": "test-key"})



class MixedAssistantQuestionTests(unittest.TestCase):
    def test_ticket_not_found_does_not_skip_project_question(self):
        ticket = "مين خلص SYNTECH-5 وإمتى؟"
        count = "كام bug مفتوحة في SYNT؟"
        missing = {"status": "not_found", "answer": "Ticket unavailable", "links": []}
        counted = {"status": "ok", "answer": "3 open bugs", "links": []}
        with patch("syntrace_ai.assistant.intent.route", return_value=None), \
             patch.object(agent, "answer_key_question", return_value=[{"type": "no_key_found"}]) as lookup, \
             patch.object(agent, "_keyless_question_result", side_effect=[missing, counted]) as answer:
            context = AccessContext("test", ("SYNTECH", "SYNT"))
            result = agent._generate_answer_result(f"{ticket}\n{count}", context)

        lookup.assert_not_called()
        self.assertEqual([call.args[0] for call in answer.call_args_list], [ticket, count])
        self.assertIn("Ticket unavailable", result["answer"])
        self.assertIn("3 open bugs", result["answer"])

    def test_single_ticket_question_keeps_ticket_lookup(self):
        question = "Who closed SYNT-5?"
        context = AccessContext("test", ("SYNT",))
        with patch("syntrace_ai.assistant.intent.route", return_value=None), \
             patch.object(agent, "answer_key_question", return_value=[]) as lookup:
            agent._generate_answer_result(question, context)
        lookup.assert_called_once_with(question, context)


class AssistantFollowupTests(unittest.TestCase):
    def test_commits_after_multiple_tickets_asks_before_querying(self):
        case = ChatContractTests()
        case.setUp()
        recorder = Recorder()
        response = case.ask(recorder, {
            "question": "commits?",
            "history": [{"question": "Show my tickets",
                         "answer": "SYNTECH-18 and SYNTECH-42"}],
        })

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["choices"], [
            "Commits for SYNTECH-18", "Commits for SYNTECH-42",
        ])
        self.assertEqual(recorder.asked, [])
        self.assertEqual(recorder.prompts, [])

    def test_commits_after_one_ticket_keeps_its_key(self):
        from syntrace_ai.assistant import conversation

        turns = conversation.from_history([
            ("Show SYNTECH-18", "It is an open ticket."),
            ("Thanks", "You're welcome."),
        ])
        self.assertEqual(conversation.standalone("commits?", turns),
                         "commits? (SYNTECH-18)")

    def test_lowercase_sprint_project_correction_keeps_the_intent(self):
        from syntrace_ai.assistant import conversation

        turns = conversation.from_history([
            ("summarize the current sprint in syntrace", "SYNDATA Sprint 5"),
        ])
        self.assertEqual(conversation.standalone("syntrace not syndata", turns),
                         "summarize the current sprint in syntrace")


    def test_product_question_does_not_reuse_a_ticket_from_history(self):
        case = ChatContractTests()
        case.setUp()
        recorder = Recorder()
        for question in (
            "tell me about syntrace", "Can you tell me about SynTrace?",
            "Give me an overview of SynTrace", "What does SynTrace do?",
            "كلمني عن SynTrace", "ممكن تشرحلي SynTrace؟",
"Summarize SynTrace",
"Can you summarize SynTrace?",
"Summarise SynTrace",
"Give me a summary of SynTrace",
        ):
            with self.subTest(question=question):
                response = case.ask(recorder, {
                    "question": question,
                    "history": [{"question": "Show SYNT-103",
                                 "answer": "SYNT-103 creates SynTraceDB."}],
                })
                self.assertEqual(response.status_code, 200)
                self.assertIn("GitHub", response.json()["answer"])
                self.assertNotIn("SYNT-103", response.json()["answer"])
        self.assertEqual(recorder.asked, [])
        self.assertEqual(recorder.prompts, [])

    def test_product_overview_does_not_consume_ticket_or_sprint_questions(self):
        from syntrace_ai.assistant.general import product_overview

        self.assertIsNone(product_overview("Tell me about SynTrace sprint 4"))
        self.assertIsNone(product_overview("Tell me about SYNT-103"))
        self.assertIsNone(product_overview("Summarize SynTrace sprint 4"))
        self.assertIsNone(product_overview("Summarize SynTrace project progress"))
        self.assertIsNone(product_overview("Summarize SYNT-103"))


    def test_followup_paraphrases_for_commits_and_corrections(self):
        from syntrace_ai.assistant import conversation

        tickets = conversation.from_history([("Show my tickets", "SYNT-18 and SYNT-42")])
        for question in ("Any commits for those?", "ابعتلي الكوميتس بتاعتهم", "وريني الكوميتات بتاعتهم"):
            with self.subTest(question=question):
                self.assertEqual(conversation.commit_followup_keys(question, tickets), ["SYNT-18", "SYNT-42"])
        self.assertEqual(conversation.commit_followup_keys("Any commits for SYNT-9?", tickets), [])

        original = "summarize the current sprint in syntrace"
        sprint = conversation.from_history([(original, "SYNDATA Sprint 5")])
        for question in ("I meant SynTrace, not SYNDATA", "SynTrace, not SYNDATA", "قصدي SynTrace مش SYNDATA"):
            with self.subTest(question=question):
                self.assertEqual(conversation.standalone(question, sprint), original)


    def test_identity_uses_profile_instead_of_the_name_in_chat_history(self):
        case = ChatContractTests()
        case.setUp()
        recorder = Recorder()
        for question in ("Who am I?", "Do you know my name?", "أنا مين؟", "اسمي إيه؟"):
            with self.subTest(question=question):
                response = case.ask(recorder, {
                    "question": question,
                    "employeeDisplayName": "Fatma Example",
                    "history": [{"question": "What did Sara do?", "answer": "Sara closed SYNT-20."}],
                })
                self.assertEqual(response.status_code, 200)
                self.assertEqual(response.json()["source"], "identity")
                self.assertIn("Fatma Example", response.json()["answer"])
                self.assertNotIn("Sara", response.json()["answer"])
        self.assertEqual(recorder.asked, [])
        self.assertEqual(recorder.prompts, [])

    def test_identity_with_no_profile_tells_the_user_it_is_unavailable(self):
        case = ChatContractTests()
        case.setUp()
        data = case.ask(Recorder(), {"question": "u know my name", "history": []}).json()
        self.assertEqual(data["source"], "identity")
        self.assertIn("unavailable", data["answer"])
