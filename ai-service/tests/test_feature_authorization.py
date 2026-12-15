"""featureAuthorization (contract 1): every source needs its own permission and stays in its own scope.

No Neo4j and no model: the context the /ask request builds is checked directly, and each source's reader
is called with a fake run_query that records what it was asked for.
"""
from organization_fixture import active_organization as setUpModule
import os
import unittest
from dataclasses import replace
from unittest import mock

from fastapi import HTTPException
from fastapi.testclient import TestClient

from syntrace_ai.api import ai_service
from syntrace_ai.github import github_graph
from syntrace_ai.graph.query_engine import AccessContext, knowledge_scopes
from syntrace_ai.workers import knowledge_worker as kw

ALL = ["Assistant.Use", "Projects.Read", "Jira.Read", "GitHub.ReadActivity", "GitHub.ReadCode",
       "Documentation.ReadApproved", "Requirements.ReadApproved", "Meetings.ReadApproved"]
SCOPES = {"jiraProjectKeys": ["synt"], "documentationProjectIds": ["doc-p"], "requirementsProjectIds": ["req-p"],
          "meetingKnowledgeProjectIds": ["meet-p"], "meetingProjectIds": ["SYNT", "new-p"],
          "gitHubProjectIds": ["gh-p"], "gitHubBindingIds": ["b1"], "gitHubUserId": 42, "gitHubLogin": "fatma"}


def request(grants=ALL, scopes=SCOPES, version=1, revision="rev-1", **extra):
    body = {"question": "q", "companyId": "acme", "employeeId": "e1", "jiraAccountId": "acc-1",
            "permissions": {"canReadApprovedMeetings": True},
            # older fields: ignored, featureAuthorization decides
            "allowedProjects": ["OTHER"], "allowedSynTraceProjectIds": ["other-p"], "allowedGitHubBindingIds": ["b9"],
            **extra}
    if version is not None:
        body["featureAuthorization"] = {"contractVersion": version, "authorizationRevision": revision,
                                        "effectivePermissions": list(grants), "sourceScopes": scopes}
    return ai_service.AskRequest.model_validate(body)


def ctx_for(grants=ALL, **kwargs):
    return ai_service._ask_context(request(grants, **kwargs))


def without(*names):
    return [g for g in ALL if g not in names]


class ContractTests(unittest.TestCase):
    def test_missing_or_other_version_or_no_revision_is_refused(self):
        for req in (request(version=None), request(version=2), request(revision=" ")):
            with self.assertRaises(HTTPException) as caught:
                ai_service._ask_context(req)
            self.assertEqual(caught.exception.status_code, 403)

    def test_assistant_use_is_required(self):
        with self.assertRaises(HTTPException):
            ctx_for(without("Assistant.Use"))

    def test_the_api_answers_403_before_reading_anything(self):
        with mock.patch.dict(os.environ, {"AI_API_KEY": "k"}), \
                mock.patch.object(ai_service, "_cached_answer", side_effect=AssertionError("read")):
            r = TestClient(ai_service.app).post("/ask", headers={"X-Internal-Api-Key": "k"},
                                                json={"question": "q", "companyId": "acme", "employeeId": "e1"})
        self.assertEqual(r.status_code, 403)

    def test_last_meeting_implementation_clarifies_before_model_or_retrieval(self):
        for question in ("Has code been written for the requirements agreed in the last meeting? (Meetings + Jira + GitHub)",
                         "المتطلبات اللي اتفقنا عليها في آخر اجتماع، اتكتب لها كود ولا لسه؟"):
            body = request(question=question, history=[]).model_dump(by_alias=True, exclude_unset=True)
            with mock.patch.dict(os.environ, {"AI_API_KEY": "k"}), \
                    mock.patch.object(ai_service, "_cached_answer", side_effect=AssertionError("model or retrieval")), \
                    mock.patch.object(ai_service, "_chat_meeting", side_effect=AssertionError("meeting query")):
                response = TestClient(ai_service.app).post("/ask", headers={"X-Internal-Api-Key": "k"}, json=body)
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.json()["source"], "clarification")

    def test_project_clarification_preserves_explicit_projects_and_source_permissions(self):
        from syntrace_ai.assistant.general import meeting_project_clarification
        question = "Have we implemented the requirements agreed at the last meeting"
        self.assertIsNone(meeting_project_clarification(question + " for project SYNT?", ctx_for()))
        self.assertIsNone(meeting_project_clarification(question, ctx_for(without("Meetings.ReadApproved"))))
        self.assertIsNone(meeting_project_clarification(question, ctx_for(scopes=dict(SCOPES, meetingProjectIds=["A"]))))

    def test_full_grants_give_each_source_only_its_own_scope(self):
        ctx = ctx_for()
        self.assertEqual(ctx.allowed_projects, ("SYNT",))                 # Jira only
        self.assertEqual(set(ctx.meeting_projects), {"SYNT", "NEW-P"})
        self.assertNotIn("OTHER", ctx.allowed_projects)                  # older field ignored
        self.assertEqual(knowledge_scopes(ctx), {"Documentation": ["doc-p"], "Requirements": ["req-p"],
                                                 "MeetingNotes": ["meet-p"]})
        self.assertEqual(github_graph._projects(ctx), ["gh-p"])
        self.assertEqual(ctx.allowed_github_binding_ids, ("b1",))
        self.assertEqual((ctx.github_user_id, ctx.github_login), ("42", "fatma"))
        self.assertTrue(ctx.can_read_meetings)
        self.assertEqual(ctx.authorization_revision, "rev-1")


class PerSourceTests(unittest.TestCase):
    def test_no_jira_read_no_jira_projects_and_no_jira_identity(self):
        ctx = ctx_for(without("Jira.Read"))
        self.assertEqual(ctx.allowed_projects, ())
        self.assertIsNone(ctx.jira_account_id)
        # a Jira key in the meeting scope gives its meetings, never its tickets
        from syntrace_ai.meetings import meeting_notes
        meetings = meeting_notes.meeting_ctx(ctx)
        self.assertEqual(set(meetings.allowed_projects), {"SYNT", "NEW-P"})
        self.assertEqual(meetings.jira_projects, ())
        with mock.patch("syntrace_ai.graph.semantic_search.semantic_search", side_effect=AssertionError("read")):
            self.assertEqual(meeting_notes.live_facts(meetings, "card payments", "SYNT"), [])

    def test_no_meetings_read_hides_meetings_and_meeting_notes(self):
        ctx = ctx_for(without("Meetings.ReadApproved"))
        self.assertFalse(ctx.can_read_meetings)
        self.assertEqual(ctx.meeting_projects, ())
        self.assertEqual(ctx.allowed_projects, ("SYNT",))
        self.assertEqual(knowledge_scopes(ctx)["MeetingNotes"], [])
        from syntrace_ai.meetings import meeting_notes
        self.assertEqual(meeting_notes.meeting_ctx(ctx).allowed_projects, ())

    def test_documentation_only(self):
        ctx = ctx_for(without("Requirements.ReadApproved", "Meetings.ReadApproved"))
        self.assertEqual(knowledge_scopes(ctx), {"Documentation": ["doc-p"], "Requirements": [], "MeetingNotes": []})

    def test_no_github_permission_no_repository(self):
        ctx = ctx_for(without("GitHub.ReadActivity", "GitHub.ReadCode"))
        self.assertEqual((ctx.github_projects, ctx.allowed_github_binding_ids, ctx.github_user_id), ((), (), None))
        self.assertFalse(github_graph.available(ctx, None))

    def test_activity_without_code(self):
        ctx = ctx_for(without("GitHub.ReadCode"))
        self.assertTrue(github_graph.available(ctx, "activity"))
        self.assertFalse(github_graph.available(ctx, "code"))
        self.assertEqual([kind for _, kind in github_graph._kinds(ctx)], ["pull_request", "commit"])
        self.assertEqual(github_graph.name_hits("open UserService.java", ctx, lambda *a, **k: 1 / 0), [])

    def test_code_without_activity(self):
        ctx = ctx_for(without("GitHub.ReadActivity"))
        self.assertFalse(github_graph.available(ctx, "activity"))
        self.assertTrue(github_graph.available(ctx, None))
        self.assertEqual([kind for _, kind in github_graph._kinds(ctx)], ["code"])
        result = github_graph.activity(ctx, lambda *a, **k: 1 / 0, key="SYNT-1")
        self.assertEqual((result["pull_requests"], result["commits"]), ([], []))


class ReaderTests(unittest.TestCase):
    def test_knowledge_search_sends_each_kind_its_own_projects(self):
        calls = []

        def run_query(query, **params):
            calls.append(params)
            return []
        with mock.patch("syntrace_ai.graph.query_engine.run_query", run_query):
            kw.search_knowledge("which db", ctx_for(without("Requirements.ReadApproved")), embed=lambda t: [[1.0]])
        self.assertEqual((calls[0]["docs"], calls[0]["reqs"], calls[0]["meetings"]), (["doc-p"], [], ["meet-p"]))

    def test_no_knowledge_permission_reads_nothing(self):
        ctx = ctx_for(without("Documentation.ReadApproved", "Requirements.ReadApproved", "Meetings.ReadApproved"))
        with mock.patch("syntrace_ai.graph.query_engine.run_query", side_effect=AssertionError("read")):
            self.assertEqual(kw.search_knowledge("x", ctx, embed=lambda t: [[1.0]]), [])

    def test_code_search_reads_only_the_kinds_it_may_show(self):
        labels = []

        def run_query(query, **params):
            labels.extend(l for l in ("CodeChunk", "PullRequest", "Commit") if f"(n:{l})" in query)
            return []
        github_graph._VECTORS.clear()
        github_graph._vectors(ctx_for(without("GitHub.ReadCode")), run_query)
        self.assertEqual(labels, ["PullRequest", "Commit"])


class CacheTests(unittest.TestCase):
    def test_a_new_authorization_revision_is_never_served_an_old_answer(self):
        made = []

        def answer(question, ctx):
            made.append(ctx.authorization_revision)
            return {"status": "ok", "answer": "a", "links": []}
        ctx = replace(ctx_for(["Assistant.Use", "Jira.Read"]), require_fresh=False)
        ai_service._answers.clear()
        with mock.patch.object(ai_service, "CACHE_SECONDS", 60), \
                mock.patch.object(ai_service, "generate_answer_result", answer), \
                mock.patch.object(ai_service.cache_version, "token", return_value="v1"):
            ai_service._cached_answer("q", ctx)
            ai_service._cached_answer("q", ctx)                                         # cached
            ai_service._cached_answer("q", replace(ctx, authorization_revision="rev-2"))  # grants changed
            ai_service._cached_answer("q", replace(ctx, allowed_projects=()))      # scope changed
        self.assertEqual(made, ["rev-1", "rev-2", "rev-1"])

    def test_meeting_scope_reduction_with_same_revision_invalidates_cached_answer(self):
        ctx = replace(ctx_for(["Assistant.Use", "Meetings.ReadApproved"]), require_fresh=False,
                      syntrace_projects=(), allowed_github_binding_ids=(), meeting_projects=("IS",))
        def answer(question, context):
            return {"status": "ok", "answer": ", ".join(context.meeting_projects), "links": []}

        with mock.patch.object(ai_service, "_answers", {}), mock.patch.object(ai_service, "CACHE_SECONDS", 60), \
                mock.patch.object(ai_service.cache_version, "token", return_value="v1"), \
                mock.patch.object(ai_service, "generate_answer_result", side_effect=answer) as generate:
            self.assertEqual(ai_service._cached_answer("meeting", ctx)["answer"], "IS")
            self.assertEqual(ai_service._cached_answer("meeting", ctx)["answer"], "IS")
            restricted = replace(ctx, meeting_projects=())
            self.assertEqual(ai_service._cached_answer("meeting", restricted)["answer"], "")
            self.assertEqual(generate.call_count, 2)



if __name__ == "__main__":
    unittest.main()
