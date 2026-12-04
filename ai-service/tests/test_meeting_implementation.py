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
