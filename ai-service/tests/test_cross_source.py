"""Cross-source questions in the TAWOS lab (SYNT-1240): 3 of 8 Jira + GitHub questions passed before.

- "project": null in a tool call made Groq refuse the call (400 tool_use_failed), twice, then a timeout.
- "(Jira + GitHub)" after a question became a question of its own ("What information are you looking for?").
- "Is it the same person?" after two parts was answered on its own, without the parts.
- "Who closed the most tickets" counted moves to a status named Done only.
- Files changed by a ticket's commits were added up from the ten listed commits only.
- A partial answer listed open bugs as if they answered "open bugs whose code changed this week".
No model and no Neo4j: fakes.
"""
import unittest
from unittest import mock

from syntrace_ai.assistant import answer_generator as ag
from syntrace_ai.assistant import graph_agent
from syntrace_ai.github import github_graph
from syntrace_ai.graph.query_engine import AccessContext

CTX = AccessContext("lab", ("IS",))


class ToolSchemaTests(unittest.TestCase):
    def test_optional_arguments_may_be_null(self):
        for tool in graph_agent.TOOLS:
            required = set(tool["function"]["parameters"].get("required") or [])
            for name, schema in tool["function"]["parameters"].get("properties", {}).items():
                if name not in required and "type" in schema:
                    self.assertIn("null", schema["type"], f"{tool['function']['name']}.{name}")


class CompoundTests(unittest.TestCase):
    def test_a_source_hint_is_not_a_question(self):
        seen = []
        with mock.patch.object(ag, "_keyless_question_result",
                               lambda q, c, allow_compound=True: seen.append(q) or {"answer": "a", "links": []}):
            ag._compound_result(["Who is assigned to IS-1?", "(Jira + GitHub)"], CTX)
        self.assertEqual(seen, ["Who is assigned to IS-1?"])
        self.assertEqual(ag._SOURCE_HINT.sub("", "Who made the most commits? (Jira + GitHub)"), "Who made the most commits?")

    def test_a_part_comparing_the_earlier_parts_is_answered_from_them(self):
        answers = {"Who closed the most tickets in Jira?": "Lucas Lotfy (259).",
                   "Who made the most commits?": "chris-barber (322)."}
        prompts = []

        def complete(prompt):
            prompts.append(prompt)
            return "No: Lucas Lotfy closed the most tickets, chris-barber made the most commits."
        with mock.patch.object(ag, "_keyless_question_result",
                               lambda q, c, allow_compound=True: {"answer": answers[q], "links": []}), \
                mock.patch.object(ag, "_complete", complete):
            result = ag._compound_result(list(answers) + ["Is it the same person?"], CTX)
        self.assertIn("Lucas Lotfy (259)", prompts[0])           # the comparison saw both answers
        self.assertIn("chris-barber (322)", prompts[0])
        self.assertTrue(result["answer"].endswith("chris-barber made the most commits."))


class TopCommittersTests(unittest.TestCase):
    def test_who_made_the_most_commits_is_counted_by_code_in_every_readable_repository(self):
        calls = []

        def activity(ctx, run_query, **kwargs):
            calls.append(kwargs)
            return {"commit_total": 2803, "commit_authors": [("chris-barber", 322), ("mark-paluch", 243)]}
        with mock.patch.object(github_graph, "available", return_value=True), \
                mock.patch.object(github_graph, "activity", activity), \
                mock.patch.object(ag, "_complete", side_effect=AssertionError("model")):
            result = ag._keyless_question_result("Who made the most commits?", CTX)
        self.assertEqual(calls, [{"kind": "commit", "limit": 0}])
        self.assertIn("- chris-barber: 322", result["answer"])
        self.assertIn("2803", result["answer"])

    def test_without_github_access_it_is_not_answered_this_way(self):
        with mock.patch.object(github_graph, "available", return_value=False), \
                mock.patch.object(github_graph, "activity", side_effect=AssertionError("read")):
            self.assertIsNone(ag._top_committers("Who made the most commits?", CTX))

    def test_a_comparison_with_top_result_is_answered_from_the_parts(self):
        with mock.patch.object(ag, "_keyless_question_result",
                               lambda q, c, allow_compound=True: {"answer": "Lucas Lotfy (396)", "links": [], "top": None}), \
                mock.patch.object(ag, "_complete", return_value="No, they are different people."):
            result = ag._compound_result(["Who closed the most tickets?", "Is TOP_RESULT the same as TOP_RESULT?"], CTX)
        self.assertTrue(result["answer"].endswith("No, they are different people."))
        self.assertNotIn("no single result", result["answer"])


class JiraVsGitHubTests(unittest.TestCase):
    ROWS = [{"key": f"A-{n}", "summary": "s", "status": "To Do", "category": "new", "url": None, "done": False,
             "merged": True, "open_pr": False, "prs": []} for n in range(1, 20)] + \
           [{"key": "Z-1", "summary": "s", "status": "In Progress", "category": "indeterminate", "url": None,
             "done": False, "merged": True, "open_pr": False, "prs": []},
            {"key": "Z-2", "summary": "s", "status": "In Review", "category": "indeterminate", "url": None,
             "done": False, "merged": True, "open_pr": False, "prs": []}]

    def run_query(self, query, **params):
        if "key_aliases" in query:
            return []
        if "MATCH (p:PullRequest)" in query:
            return self.ROWS
        return []

    def check(self, **kwargs):
        ctx = AccessContext("lab", ("A", "Z"), github_projects=("p",), allowed_github_binding_ids=("b",))
        return github_graph.jira_vs_github(ctx, self.run_query, **kwargs)

    def test_in_progress_tickets_are_not_cut_behind_to_do_ones(self):
        result = self.check()
        self.assertEqual(result["counts"]["merged_open"], 21)
        self.assertEqual([i["key"] for i in result["items"]["merged_open"][:2]], ["Z-1", "Z-2"])

    def test_the_status_filter(self):
        self.assertEqual([i["key"] for i in self.check(status="in progress")["items"]["merged_open"]], ["Z-1", "Z-2"])
        self.assertEqual([i["key"] for i in self.check(status="In Review")["items"]["merged_open"]], ["Z-2"])


class ClosedWithoutCodeTests(unittest.TestCase):
    """ "Closed in Jira with no linked commit": every done ticket of a project with code, also the ones no
    pull request mentions; "closed" means the done category (Closed, Resolved, Complete...)."""

    def run_query(self, query, **params):
        if "AS linked" in query:
            return [{"k": "Z-1", "linked": True}, {"k": "Z-2", "linked": False}]   # Z-2: an unmerged PR only
        if "$code_projects" in query:
            self.assertEqual(params["code_projects"], ["Z"])
            return [{"key": k, "summary": "s", "status": st, "url": None}
                    for k, st in (("Z-1", "Closed"), ("Z-2", "Resolved"), ("Z-3", "Complete"), ("Z-4", "Closed"))]
        return []

    def test_every_done_ticket_without_code_is_counted(self):
        ctx = AccessContext("lab", ("Z", "OTHER"), github_projects=("p",), allowed_github_binding_ids=("b",))
        for status in (None, "closed", "done", "Resolved"):   # each a word for the done category
            result = github_graph.jira_vs_github(ctx, self.run_query, status=status)
            self.assertEqual(result["counts"]["done_unmerged"], 3, status)        # Z-2, Z-3, Z-4; Z-1 has code
            self.assertEqual([i["key"] for i in result["items"]["done_unmerged"]], ["Z-2", "Z-3", "Z-4"])
        self.assertEqual(github_graph.jira_vs_github(ctx, self.run_query, status="In Review")["counts"]["done_unmerged"], 0)
        result = github_graph.jira_vs_github(ctx, self.run_query, limit=2)
        self.assertIn("no commit mentions them: 3 (the first 2 are listed; say the total, 3, in the answer)",
                      github_graph.jira_vs_github_context(result))


class DirectCrossSourceAnswerTests(unittest.TestCase):
    def test_closed_ticket_answer_keeps_the_full_count(self):
        evidence = {"counts": {"done_unmerged": 1575},
                    "items": {"done_unmerged": [{"key": "IS-1", "status": "Closed"}]}}
        with mock.patch.object(github_graph, "available", return_value=True), \
                mock.patch.object(github_graph, "jira_vs_github", return_value=evidence) as search, \
                mock.patch.object(ag, "_complete", side_effect=AssertionError("model")):
            result = ag._keyless_question_result(
                "Which tickets were closed in Jira with no linked commit? (Jira + GitHub)", CTX)
        self.assertEqual(search.call_args.kwargs, {"status": "done"})
        self.assertIn("1,575 Jira tickets", result["answer"])
        self.assertIn("Showing 1 of 1,575", result["answer"])

    def test_no_recent_activity_answers_without_listing_unverified_bugs(self):
        with mock.patch.object(github_graph, "available", return_value=True), \
                mock.patch.object(github_graph, "activity", return_value={"commit_total": 0, "pr_total": 0}) as search, \
                mock.patch.object(ag, "_complete", side_effect=AssertionError("model")):
            result = ag._keyless_question_result(
                "Which open bugs had their code changed this week? (Jira + GitHub)", CTX)
        self.assertEqual(search.call_args.kwargs, {"since_days": 8, "limit": 0})
        self.assertIn("no open bugs with matching code activity", result["answer"])

    def test_recent_activity_uses_the_existing_path(self):
        with mock.patch.object(github_graph, "available", return_value=True), \
                mock.patch.object(github_graph, "activity", return_value={"commit_total": 0, "pr_total": 1}):
            self.assertIsNone(ag._open_bugs_without_recent_changes(
                "Which open bugs had their code changed this week?", CTX))

    def test_no_github_access_never_reads_activity(self):
        with mock.patch.object(github_graph, "available", return_value=False), \
                mock.patch.object(github_graph, "activity", side_effect=AssertionError("read")):
            self.assertIsNone(ag._open_bugs_without_recent_changes(
                "Which open bugs had their code changed this week?", CTX))


class ReportRegressionTests(unittest.TestCase):
    def test_backend_mapping_requires_both_permissions_and_all_three_scopes(self):
        from test_feature_authorization import ctx_for, SCOPES, without
        link = {"bindingId": "b1", "synTraceProjectId": "gh-p", "jiraProjectKey": "synt"}
        scopes = dict(SCOPES, gitHubJiraProjectBindings=[link, dict(link, bindingId="other"),
                      dict(link, synTraceProjectId="other"), dict(link, jiraProjectKey="OTHER")])
        self.assertEqual(ctx_for(scopes=scopes).github_jira_project_bindings, (("b1", "gh-p", "SYNT"),))
        for grant in ["GitHub.ReadActivity", "Jira.Read"]:
            self.assertEqual(ctx_for(without(grant), scopes=scopes).github_jira_project_bindings, ())
        self.assertIsNone(ctx_for().github_jira_project_bindings)
        self.assertEqual(ctx_for(scopes=dict(SCOPES, gitHubJiraProjectBindings=[])).github_jira_project_bindings, ())

    def test_bound_repo_without_mentions_counts_authorized_done_tickets(self):
        ctx = AccessContext("lab", ("CLOV",), github_projects=("p",), allowed_github_binding_ids=("b",),
                            github_jira_project_bindings=(("b", "p", "CLOV"),))
        def query(q, **params):
            if "AS jira_project" in q:
                self.assertEqual((params["allowed"], params["bindings"], params["projects"]), (["CLOV"], ["b"], ["p"]))
                return [{"jira_project": "CLOV"}]
            if "$code_projects" in q:
                self.assertEqual(params["code_projects"], ["CLOV"])
                return [{"key": "CLOV-1", "summary": "Issue", "status": "Closed", "url": None}]
            return []
        result = github_graph.jira_vs_github(ctx, query)
        self.assertEqual(result["counts"]["done_unmerged"], 1)

    def test_comments_and_meetings_return_without_github_or_a_model(self):
        from syntrace_ai.graph import query_engine as graph
        ctx = AccessContext("lab", ("IS",), meeting_projects=("approved-project",))
        card = {"key": "IS-1", "status": "Done", "summary": "Issue"}
        with mock.patch.object(graph, "get_workitem_card", return_value=card), \
                mock.patch.object(graph, "find_comments", return_value=[
                    {"author": "Sara", "text": "Merged into shared branch https://github.com/org/repo/tree/private"}]), \
                mock.patch.object(graph, "run_query", return_value=[]) as meeting, \
                mock.patch.object(github_graph, "activity", side_effect=AssertionError("GitHub read")):
            result = ag.generate_answer_result("What do the comments on IS-1 say, and does it match the meeting?", ctx)
        self.assertIn("Sara: Merged into shared branch", result["answer"])
        self.assertNotIn("private", result["answer"])
        self.assertIn("cannot confirm", result["answer"])
        self.assertEqual(meeting.call_args.kwargs["meetings"], ["approved-project"])

    def test_report_uses_ticket_scoped_activity_and_skips_denied_meetings(self):
        from syntrace_ai.graph import query_engine as graph
        ctx = AccessContext("lab", ("IS",), can_read_meetings=False, github_projects=("p",),
                            allowed_github_binding_ids=("b",))
        with mock.patch.object(graph, "get_workitem_card", return_value={"key":"IS-1","summary":"Issue","status":"Done"}), \
                mock.patch.object(graph, "find_comments", return_value=[]), \
                mock.patch.object(graph, "run_query", side_effect=AssertionError("unexpected read")), \
                mock.patch.object(github_graph, "activity", return_value={"commit_total":30,"pr_total":1,"commits":[]}) as activity:
            result = ag.generate_answer_result("Full report on IS-1: ticket, comments, code and meetings", ctx)
        self.assertEqual(activity.call_args.kwargs["key"], "IS-1")
        self.assertIn("30 commits", result["answer"])
        self.assertIn("outside your access", result["answer"])


class CompoundTimeTests(unittest.TestCase):
    def test_answered_parts_come_back_when_the_time_runs_out(self):
        from syntrace_ai.assistant import cancel
        token = cancel.start("corr-compound", 70)
        try:
            def part(q, c, allow_compound=True):
                if q.startswith("Who made"):
                    raise cancel.TimeUp()
                return {"answer": "Lucas Lotfy (396)", "links": [], "top": None}
            with mock.patch.object(ag, "_keyless_question_result", part):
                with self.assertRaises(cancel.TimeUp):
                    ag._compound_result(["Who closed the most tickets?", "Who made the most commits?"], CTX)
            found = cancel.partial()
            self.assertEqual(found["source"], "partial")
            self.assertIn("Lucas Lotfy (396)", found["answer"])
            self.assertIn("ran out of time before answering the rest", found["answer"])
        finally:
            cancel.finish(token)


class GitHubTotalsTests(unittest.TestCase):
    def test_a_tickets_files_and_the_top_committers_count_every_commit(self):
        result = {"repos": ["hyperledger-indy/indy-sdk"], "pull_requests": [], "pr_total": 0,
                  "commits": [], "commit_total": 30, "commit_files": 76,
                  "commit_authors": [("artem-ivanov", 20), ("nikita-khateev", 10)]}
        text = github_graph.activity_context(result)
        self.assertIn("Commits on the default branch: 30 (newest first); 76 distinct files changed across all 30", text)
        self.assertIn("Most commits (all matching commits counted): artem-ivanov 20, nikita-khateev 10", text)


class PartialWordingTests(unittest.TestCase):
    def test_a_partial_answer_says_it_is_not_the_answer(self):
        walk = graph_agent.Walk(CTX, "Which open bugs had their code changed this week?")
        walk.urls = {"IS-1": "https://jira.test/IS-1"}
        rows = [{"key": "IS-1", "summary": "bug", "status": "Open", "assignee": "Sara", "url": "https://jira.test/IS-1"}]
        with mock.patch.object(graph_agent, "ticket_lines", return_value=rows):
            text = graph_agent._found_so_far(walk.question, walk)["answer"]
        self.assertIn("this is not the answer yet", text)


if __name__ == "__main__":
    unittest.main()
