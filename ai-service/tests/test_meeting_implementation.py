"""Known cross-source questions must finish without inference and preserve source scopes."""
from dataclasses import replace
import os
from unittest.mock import patch
from uuid import uuid4

import pytest

from syntrace_ai.assistant import answer_generator, conversation, cross_source
from syntrace_ai.graph import query_engine as graph


QUESTION = "Has code been written for the requirements agreed in the last meeting?"
SCOPED = "For Jira project IS, has code been written for the requirements agreed in its last meeting?"
CTX = graph.AccessContext("lab", ("IS",), meeting_projects=("IS", "OTHER"),
                          github_projects=("syn-is",), allowed_github_binding_ids=("binding",),
                          github_jira_project_bindings=(("binding", "syn-is", "IS"),))


def test_project_scope_and_followup_need_no_model():
    with patch.object(graph, "run_query") as query:
        assert cross_source.answer(QUESTION, CTX)["source"] == "clarification"
        assert "outside" in cross_source.answer(SCOPED, replace(CTX, meeting_projects=("OTHER",)))["answer"]
        query.assert_not_called()
        query.return_value = []
        turns = [(0, QUESTION, cross_source.project_prompt(QUESTION), [])]
        rewritten = conversation.standalone("IS", turns)
        assert cross_source.implementation_intent(rewritten) == (True, "IS")
        result = answer_generator.generate_answer_result(rewritten, CTX)
        assert "IS" in result["answer"] and "No approved" in result["answer"]
        assert query.call_args.kwargs["project"] == "IS"


@pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1", reason="requires a lab Neo4j")
def test_real_scoped_meeting_chain_and_unapproved_latest():
    tenant = "cross-regression-" + uuid4().hex
    ctx = replace(CTX, tenant_id=tenant)
    with graph.get_driver().session() as session, session.begin_transaction() as tx:
        tx.run("""
            CREATE (s:Source {tenant_id:$t, project_key:'IS', status:'approved', meeting_date:'2026-01-01', title:'Planning'}),
                   (s)-[:HAS_ITEM]->(i:MeetingItem {uid:'req', status:'approved', type:'requirement', text:'Login'}),
                   (i)-[:MENTIONS]->(w:WorkItem {tenant_id:$t, key:'IS-1', project_key:'IS', key_aliases:['IS-9']}),
                   (r:GitHubRepository {tenant_id:$t, full_name:'sample/repo', binding_id:'binding', syntrace_project_id:'syn-is'}),
                   (:Commit {tenant_id:$t, sha:'abcd123456789', jira_keys:['IS-9'], binding_id:'binding',
                             syntrace_project_id:'syn-is'})-[:IN_REPO]->(r),
                   (:PullRequest {tenant_id:$t, number:12, jira_keys:['IS-1'], binding_id:'binding',
                                  syntrace_project_id:'syn-is'})-[:IN_REPO]->(r)
        """, t=tenant).consume()
        with patch.object(graph, "run_query", side_effect=lambda q, **params: list(tx.run(q, **params))):
            answer = answer_generator.generate_answer_result(SCOPED, ctx)["answer"]
            assert all(x in answer for x in ("Login", "IS-1", "abcd123", "PR #12"))
            for restricted in (replace(ctx, allowed_projects=()), replace(ctx, github_jira_project_bindings=()),
                               replace(ctx, can_read_github_activity=False)):
                answer = cross_source.answer(SCOPED, restricted)["answer"]
                assert "abcd123" not in answer and "PR #12" not in answer
            tx.run("CREATE (:Source {tenant_id:$t, project_key:'IS', status:'pending_review', "
                   "meeting_date:'2026-02-01', title:'Unapproved title'})", t=tenant).consume()
            answer = cross_source.answer(SCOPED, ctx)["answer"]
            assert "No approved" in answer and "Unapproved title" not in answer and "Login" not in answer
        tx.rollback()

ACTION_Q = "What were the action items from the last meeting, and were they turned into tickets and finished?"
ACTION_AR = "إيه الـ action items من آخر اجتماع، واتعملها تذاكر واتخلصت ولا لأ؟"


@pytest.mark.parametrize("question", [ACTION_Q + " (Meetings + Jira)", ACTION_AR])
def test_action_project_clarification_and_scope(question):
    with patch.object(graph, "run_query") as read:
        result = cross_source.answer(question, CTX)
        assert result["source"] == "clarification"
        scoped = conversation.standalone("IS", [(0, question, result["answer"], [])])
        assert cross_source.meeting_intent(scoped) == ("actions", "IS")
        denied = cross_source.answer(scoped, replace(CTX, meeting_projects=("OTHER",)))
        assert denied["source"] == "graph_query"
        read.assert_not_called()


@pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1", reason="requires a lab Neo4j")
def test_actions_follow_publication_and_mention_as_distinct_evidence():
    tenant = "action-regression-" + uuid4().hex
    ctx = replace(CTX, tenant_id=tenant)
    question = "For Jira project IS, " + ACTION_Q
    with graph.get_driver().session() as session, session.begin_transaction() as tx:
        tx.run("""
            CREATE (s:Source {tenant_id:$t, project_key:'IS', status:'approved', title:'Planning'}),
                   (s)-[:HAS_ITEM]->(a:MeetingItem {uid:'action', status:'approved', type:'action_item', text:'Add search'}),
                   (s)-[:HAS_ITEM]->(:MeetingItem {uid:'p', status:'pending', type:'action_item', text:'Private item'}),
                   (a)-[:HAS_DRAFT]->(:DraftTask)-[:PUBLISHED_AS]->(w:WorkItem {
                        tenant_id:$t, project_key:'IS', key:'IS-7', statusCategory:'done'}),
                   (a)-[:MENTIONS]->(w),
                   (a)-[:MENTIONS]->(:WorkItem {tenant_id:$t, project_key:'IS', key:'IS-8', statusCategory:'new'}),
                   (a)-[:MENTIONS]->(:WorkItem {tenant_id:$t, project_key:'IS', key:'IS-9'}),
                   (a)-[:MENTIONS]->(:WorkItem {tenant_id:$t, project_key:'OTHER', key:'OTHER-10'})
        """, t=tenant).consume()
        with patch.object(graph, "run_query", side_effect=lambda q, **params: list(tx.run(q, **params))) as read:
            answer = answer_generator.generate_answer_result(question, ctx)["answer"]
            assert read.call_count == 1
            assert answer.count("IS-7") == 1 and "IS-7 (created from draft, finished)" in answer
            assert "IS-8 (linked to item, unfinished)" in answer
            assert "IS-9 (linked to item, completion unknown)" in answer
            assert "Private item" not in answer and "OTHER-10" not in answer
            restricted = cross_source.answer(question, replace(ctx, allowed_projects=()))["answer"]
            assert "Add search" in restricted and "no visible linked Jira ticket" in restricted
            assert "IS-7" not in restricted
        tx.rollback()


@pytest.mark.parametrize("ctx", [replace(CTX, can_read_meetings=False), replace(CTX, meeting_projects=())])
def test_actions_without_meeting_access_avoid_graph_reads(ctx):
    with patch.object(graph, "run_query") as read:
        assert "outside" in cross_source.answer(ACTION_Q, ctx)["answer"]
        read.assert_not_called()


@pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1", reason="requires a lab Neo4j")
def test_latest_action_visibility_and_display_boundary():
    tenant = "action-boundary-" + uuid4().hex
    ctx = replace(CTX, tenant_id=tenant, meeting_projects=("IS",))
    with graph.get_driver().session() as session, session.begin_transaction() as tx:
        def ask():
            return answer_generator.generate_answer_result(ACTION_Q, ctx)["answer"]

        with patch.object(graph, "run_query", side_effect=lambda q, **params: list(tx.run(q, **params))):
            tx.run("""
                CREATE (other:Source {tenant_id:$other, project_key:'IS', status:'approved', meeting_date:'2027-01-01'}),
                       (other)-[:HAS_ITEM]->(:MeetingItem {uid:'secret', status:'approved', type:'action_item', text:'Foreign action'}),
                       (:Source {tenant_id:$t, project_key:'IS', status:'approved', meeting_date:'2026-01-01'})
            """, t=tenant, other=tenant+"-other").consume()
            assert "No approved action items" in ask()
            for start, end in [(1, 30), (31, 31)]:
                tx.run("""
                    MATCH (s:Source {tenant_id:$t})
                    UNWIND range($start,$end) AS n
                    CREATE (s)-[:HAS_ITEM]->(:MeetingItem {uid:toString(100+n), status:'approved',
                            type:'action_item', text:'Action '+toString(n)})
                """, t=tenant, start=start, end=end).consume()
                answer = ask()
                assert answer.count("no visible linked Jira ticket") == 30
                assert ("Showing the first 30" in answer) == (end == 31)
                assert "Foreign action" not in answer and "Action 31" not in answer
            tx.run("CREATE (:Source {tenant_id:$t, project_key:'IS', status:'pending_review', "
                   "meeting_date:'2026-02-01', title:'Private planning'})", t=tenant).consume()
            answer = ask()
            assert "No approved action items" in answer
            assert "Private planning" not in answer and "Action 1" not in answer
        tx.rollback()
