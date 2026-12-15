"""Count questions answered as asked (SYNT-1213), from the server's chat log, and Gemini without a seed."""
import json
import os
import unittest
from unittest import mock

from syntrace_ai.assistant import analytics, llm_client


def planned(question, **raw):
    """The planner's reply for the question (a plan that left the grouping out), after the hints."""
    return analytics.question_hints(analytics.parse_plan(json.dumps({"kind": "aggregate", **raw})), question)


class GroupingTests(unittest.TestCase):
    def test_who_has_the_most_gets_names(self):
        self.assertEqual(planned("Who has the most open tickets?", status_category="open")["group_by"], "assignee")
        self.assertEqual(planned("مين عليه أكتر تذاكر مفتوحة؟")["group_by"], "assignee")
        self.assertEqual(planned("Who worked the most on the project this month?", metric="time_logged")["group_by"],
                         "assignee")

    def test_a_breakdown_by_a_field(self):
        cases = {"Break down the open tickets by assignee": "assignee",
                 "Break down the tickets by status": "status",
                 "وزعلي التذاكر حسب الـ status": "status",
                 "open tickets per project": "project",
                 "count bugs by priority": "priority"}
        for question, group in cases.items():
            self.assertEqual(planned(question)["group_by"], group, question)

    def test_which_project_has_the_most(self):
        self.assertEqual(planned("Which project has the most open bugs?")["group_by"], "project")

    def test_least_is_ascending(self):
        plan = planned("Who has the least open tickets?")
        self.assertEqual((plan["group_by"], plan["order"]), ("assignee", "ASC"))

    def test_the_planners_own_grouping_is_kept(self):
        self.assertEqual(planned("Who has the most open tickets?", group_by="project")["group_by"], "project")

    def test_a_plain_count_stays_a_count(self):
        self.assertIsNone(planned("How many open bugs are there?", issuetype="Bug")["group_by"])
        self.assertIsNone(planned("كام تذكرة مفتوحة في SYNDATA؟", project="SYNDATA")["group_by"])

    def test_other_plans_pass_through(self):
        self.assertEqual(analytics.question_hints({"kind": "general"}, "who are you"), {"kind": "general"})
        self.assertIsNone(analytics.question_hints(None, "x"))


class NextSprintTests(unittest.TestCase):
    def test_next_sprint_is_the_planned_sprint(self):
        for sprint in ("next", "Next sprint", "upcoming", "الجاي", "السبرنت الجاي"):
            self.assertEqual(planned("What is planned for the next sprint?", sprint=sprint)["sprint"], "next")

    def test_the_query_reads_future_sprints_and_says_so(self):
        from syntrace_ai.graph.query_engine import AccessContext
        plan = planned("What is planned for the next sprint?", sprint="next")
        clause, _ = analytics._match(plan, AccessContext("acme", ("SYNTECH",)))
        self.assertIn("fs.state = 'future'", clause)
        self.assertIn("in the next sprint", analytics._describe(plan, False))
        self.assertNotIn("in next", analytics._describe(plan, False).replace("in the next", ""))

    def test_a_named_sprint_is_unchanged(self):
        self.assertEqual(planned("tickets in Sprint 4", sprint="Sprint 4")["sprint"], "Sprint 4")


class GeminiSeedTests(unittest.TestCase):
    def test_gemini_gets_no_seed_and_the_others_keep_it(self):
        with mock.patch.dict(os.environ, {"MEETING_LLM_SEED": "7"}):
            self.assertNotIn("seed", llm_client._payload("gemini-3.1-flash-lite", "p", 0, provider="gemini"))
            self.assertEqual(llm_client._payload("ernie", "p", 0, provider="openrouter")["seed"], 7)
            self.assertEqual(llm_client._payload("m", "p", 0)["seed"], 7)

    def test_the_gemini_request_is_sent_without_seed(self):
        sent = {}

        class Response:
            status_code = 200

            def json(self):
                return {"choices": [{"message": {"content": "ok"}}]}

        def post(url, json=None, **kwargs):
            sent.update(json)
            return Response()
        with mock.patch.dict(os.environ, {"GEMINI_API_KEY": "k", "MEETING_LLM_SEED": "7"}), \
                mock.patch("requests.post", post):
            self.assertEqual(llm_client._gemini("gemini-3.1-flash-lite", "hi", 0), "ok")
        self.assertNotIn("seed", sent)


if __name__ == "__main__":
    unittest.main()
