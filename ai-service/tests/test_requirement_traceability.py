import unittest
from syntrace_ai.graph.traceability import verification_answer
from syntrace_ai.assistant.answer_generator import build_prompt


class RequirementEvidenceTests(unittest.TestCase):
    def test_missing_sql_outcomes_are_reported_without_confirming_them(self):
        cases = [
            ("Was requirement R deployed?", "deployment evidence"),
            ("Was the requirement tested?", "latest execution"),
            ("What is the change impact on the requirement?", "visible evidence"),
            ("Is the requirement defect fixed?", "latest retest"),
            ("Which commit is confirmed for the requirement?", "reviewed link"),
            ("هل المتطلب اتسلم؟", "بصمة الأدلة"),
        ]
        for question, needed in cases:
            with self.subTest(question=question):
                result = verification_answer(question)
                self.assertEqual(result["status"], "no_results")
                self.assertIn(needed, result["answer"])

    def test_named_requirement_verification_needs_authorized_records(self):
        for question in (
            "Is requirement Login with Google implemented?",
            "Has the requirement SSO / OAuth 2.0 been fully verified?",
            "هل المتطلب تسجيل الدخول اتنفذ؟",
            "هل متطلب Login باستخدام Google تم التحقق منه؟",
            "هل المتطلبات الخاصة بالدخول تم تنفيذها؟",
        ):
            with self.subTest(question=question):
                result = verification_answer(question)
                self.assertEqual(result["status"], "no_results")
                self.assertEqual(result["source"], "traceability")
                self.assertEqual(result["links"], [])

    def test_ordinary_repository_or_jira_activity_remains_searchable(self):
        self.assertIsNone(verification_answer("What changed in PR #203?"))
        self.assertIsNone(verification_answer("Show Jira issues mentioning requirements"))
        self.assertIn("manual", build_prompt("requirements?", "evidence").lower())


class BackendRecordTests(unittest.TestCase):
    def test_visibility_revision_and_manual_outcomes(self):
        from uuid import uuid4
        from syntrace_ai.graph.traceability_records import (
            DefectRecord, DeliveryRecord, GitHubConfirmation, RequirementCase, RequirementRevision)
        current = RequirementRevision(requirementId=uuid4(), evidenceId=uuid4(), sourceVersion=2)
        fields = current.model_dump()
        changed = current.model_copy(update={"sourceVersion": 3, "evidenceId": uuid4()})
        file = GitHubConfirmation(**fields, linkId="sql-link", bindingId="b", entityId="path",
                                  kind="file", confirmedGitHubSourceVersion=1, currentGitHubSourceVersion=1,
                                  state="confirmed")
        self.assertIsNone(file.visible_state(current, {"b"}, set()))
        self.assertEqual(file.visible_state(current, set(), {"b"}), "confirmed")
        self.assertEqual(file.visible_state(changed, set(), {"b"}), "needsReview")
        self.assertEqual(file.model_copy(update={"currentGitHubSourceVersion": 2}).visible_state(
            current, set(), {"b"}), "needsReview")
        case_id = uuid4()
        case = RequirementCase(**fields, testCaseId=case_id, latestExecution={
            "testCaseId": case_id, "executionId": uuid4(), "sequence": 3, "outcome": "passed"})
        self.assertEqual(case.current_execution(current).evidenceType, "manualReported")
        self.assertIsNone(case.current_execution(changed))
        defect = DefectRecord(**fields, linkId="d", issueKey="A-1", defectState="closedInJira",
                              linkState="confirmed", retestState="pending")
        self.assertEqual(defect.current_retest(current), "pending")
        self.assertEqual(defect.current_retest(changed), "needsReview")
        delivery = DeliveryRecord(**fields, state="acceptedByReviewer", evidenceFingerprint="current")
        self.assertEqual(delivery.current_state(current, "current"), "acceptedByReviewer")
        self.assertEqual(delivery.current_state(current, "old"), "needsReview")
