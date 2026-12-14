import os
from uuid import uuid4

import pytest
from test_traceability_lookup import REV, ask, body, evaluation, item, page, plan

from syntrace_ai.api.ai_service import AskRequest
from syntrace_ai.assistant.traceability_intent import parse


@pytest.mark.parametrize("question,term", [
    ("هل الـLogin اتعمله testing واتسلّم فعلًا؟", "Login"),
    ("هل تم اختبار متطلب تسجيل الدخول؟", "تسجيل الدخول"),
    ("هل الباج بتاع Login اتقفل واتعمله retest؟", "Login"),
    ("Was the Login requirement tested and delivered?", "Login"),
    ("Which PRs are linked to the Login requirement?", "Login"),
    ("What is the change impact of Login?", "Login"),
    ("هل المتطلب اتسلم؟", ""),
    ("Login is Done in Jira but the test failed. Is it delivered?", "Login"),
    ("لو Login في Jira Done بس الاختبار فشل هل اتسلم؟", "Login"),
    ("The Login bug is closed without a retest. Is it fixed?", "Login"),
    ("هل الـLogin اتقفل من غير retest؟", "Login"),
    ("Is Login ready for review?", "Login"),
    ("Was requirement R deployed?", "R"),
    ("Was the requirement tested?", ""),
    ("What is the coverage of the password reset requirement?", "password reset"),
    ("What is the change impact of requirement 'Reset password'?", "Reset password"),
])
def test_subject(body, question, term):
    intent = parse(AskRequest(**dict(body, question=question)))
    assert intent.term == term


@pytest.mark.parametrize("q", ["What changed in PR #203?", "Was ABC-123 deployed?",
                               "Who tested this branch?", "Show Jira issues mentioning requirements",
                               "What is requirement coverage?", "hello"])
def test_regular_chat(body, q):
    assert parse(AskRequest(**dict(body, question=q))) is None


def report(body, plan, q, result):
    plan[1].extend([(REV, page()), (REV, result)])
    return ask(dict(body, question=q))


def test_contradictions_and_scope(body, plan):
    e = evaluation()
    e["coverage"] = dict(jira=dict(state="available", linkedWorkItems=1, doneWorkItems=1),
                         testing=dict(currentCases=2, reportedFailed=1, executionCoveragePercent=50))
    e["delivery"] = dict(state="acceptedByReviewer", latestDecision=dict(
        decision="accepted", **item()["citation"]), blockers=[])
    text = report(body, plan, "Was the Reset password requirement tested and delivered?", e)["answer"]
    assert "Done 1/1" in text and "failed" in text and "50%" in text
    assert "Needs another review" in text and "deployment is unverified" in text


@pytest.mark.parametrize("state,expected", [("available","Done 0/0"),("partial","Done unknown/unknown"),
                                             ("restricted","Jira — unknown")])
def test_zero_vs_unknown(body, plan, state, expected):
    e = evaluation()
    e["coverage"]["jira"] = dict(state=state, linkedWorkItems=0, doneWorkItems=0)
    assert expected in report(body,plan,"Show coverage for requirement Reset",e)["answer"]


def test_approval_requires_matching_evidence(body,plan):
    e = evaluation()
    decision = dict(decision="accepted", **item()["citation"])
    e["delivery"] = dict(state="acceptedByReviewer",latestDecision=decision,blockers=[])
    q = "Was the Reset requirement deployed?"
    answer = report(body,plan,q,e)["answer"]
    assert "Accepted by a reviewer" in answer and "deployment is unverified" in answer
    decision["evidenceId"] = str(uuid4())
    assert "Accepted by a reviewer" not in report(body,plan,q,e)["answer"]


def test_button_and_pending_retest(body,plan):
    plan[1].append((REV,page(2)))
    first = ask(dict(body,question="Was the Reset bug retested?"))
    e = evaluation()
    e["evidence"]["defects"] = dict(state="available",items=[dict(
        **item()["citation"],issueKey="LAB-5",linkState="confirmed",defectState="closedInJira",retestState="pending")])
    text = report(body,plan,first["choices"][0],e)["answer"]
    assert "pending" in text and "unverified" in text and "LAB-5" in text
    assert "Delivery" not in text


@pytest.mark.parametrize("change", [dict(currentGitHubSourceVersion=2),dict(state="needsReview"),
    dict(url="https://github.com.evil/owner/repo/pull/42"),dict(repository="other/repo"),
    dict(evidenceId=str(uuid4())),dict(kind="file"),dict(bindingId=None)])
def test_no_unverified_url(body,plan,change):
    e = evaluation()
    row = dict(**item()["citation"],bindingId="b",entityId="42",kind="pull_request",repository="owner/repo",
               state="confirmed",currentGitHubSourceVersion=1,confirmedGitHubSourceVersion=1,
               url="https://github.com/owner/repo/pull/42")
    row.update(change)
    e["evidence"]["github"] = dict(state="available",readActivity=True,readCode=False,items=[row])
    answer = report(body,plan,"Which PRs are linked to the Reset requirement?",e)
    assert not answer["links"] and "https:" not in answer["answer"]


@pytest.mark.skipif(os.getenv("NEO4J_INTEGRATION") != "1", reason="requires lab Neo4j")
def test_real_graph_done_cannot_override_live_denial(body,plan):
    from syntrace_ai.graph.query_engine import get_driver
    tenant = "test-chat-" + uuid4().hex
    body.update(companyId=tenant, question="هل متطلب تسجيل الدخول اتسلم؟")
    plan[1].extend([(REV,page()),403])
    with get_driver().session() as session:
        try:
            session.run("CREATE (:WorkItem {tenant_id:$t, uid:$t, key:'LAB-1',status:'Done'})",
                        t=tenant).consume()
            response = ask(body)
            assert response["status"] == "no_results" and "LAB-1" not in response["answer"]
            assert len(plan[0]) == 2
        finally:
            session.run("MATCH (w:WorkItem {tenant_id:$t,uid:$t}) DELETE w",t=tenant).consume()
