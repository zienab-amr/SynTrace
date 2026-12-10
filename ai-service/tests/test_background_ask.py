"""Late answers (SYNT-1227): with "background": true a question that is still working after the foreground
time gets 202 and goes on; GET /ask/{correlationId} returns it when it is ready. The user may keep
chatting meanwhile: a newer message in the same chat does not stop it, DELETE does.
No model and no Neo4j: the answer is a fake that waits for the test to release it.
"""
from organization_fixture import active_organization as setUpModule
import os
import threading
import time
import unittest
from unittest import mock

from feature_auth import AuthClient
from syntrace_ai.api import ai_service
from syntrace_ai.assistant import cancel

KEY = {"X-Internal-Api-Key": "k"}
BODY = {"question": "which tickets in APIKIT need attention?", "companyId": "acme", "employeeId": "e1",
        "conversationId": "chat-1", "history": [], "allowedProjects": ["APIKIT"]}


class Slow:
    """_cached_answer that blocks until released; records how much time and patience each question had."""

    def __init__(self):
        self.release = threading.Event()
        self.seen = []

    def __call__(self, question, ctx):
        self.seen.append((question, cancel.left(), cancel.patient()))
        if "slow" in question:
            while not self.release.is_set():
                cancel.check()   # what every model call does: stops on DELETE or the deadline
                time.sleep(0.01)
        return {"status": "ok", "answer": f"answer to {question}", "links": [], "source": "agent"}


class BackgroundTests(unittest.TestCase):
    def setUp(self):
        self.slow = Slow()
        ai_service._jobs.clear()
        self.patches = [mock.patch.dict(os.environ, {"AI_API_KEY": "k"}),
                        mock.patch.object(ai_service, "_cached_answer", self.slow),
                        mock.patch.object(ai_service, "ASK_FOREGROUND_SECONDS", 0.3)]
        for p in self.patches:
            p.start()
        self.client = AuthClient(ai_service.app)

    def tearDown(self):
        self.slow.release.set()
        for job in list(ai_service._jobs.values()):
            job.future.result(timeout=5) if not job.future.done() else None
        for p in reversed(self.patches):
            p.stop()
        ai_service._jobs.clear()

    def ask(self, question, correlation, background=True, **extra):
        return self.client.post("/ask", headers={**KEY, "X-Correlation-Id": correlation},
                                json={**BODY, "question": question, "background": background, **extra})

    def get(self, correlation, employee="e1"):
        return self.client.get(f"/ask/{correlation}", headers=KEY,
                               params={"companyId": "acme", "employeeId": employee})

    def wait_done(self, correlation):
        ai_service._jobs[correlation].future.result(timeout=5)

    def test_a_quick_question_is_answered_at_once(self):
        reply = self.ask("quick one", "c-quick")
        self.assertEqual(reply.status_code, 200)
        self.assertEqual(reply.json()["answer"], "answer to quick one")

    def test_a_slow_question_comes_back_later(self):
        reply = self.ask("slow one", "c-slow")
        self.assertEqual(reply.status_code, 202)
        self.assertEqual(reply.json(), {"status": "working", "correlationId": "c-slow"})
        self.assertEqual(self.get("c-slow").status_code, 202)
        self.slow.release.set()
        self.wait_done("c-slow")
        done = self.get("c-slow")
        self.assertEqual(done.status_code, 200)
        self.assertEqual((done.json()["answer"], done.json()["correlationId"]), ("answer to slow one", "c-slow"))

    def test_a_background_question_has_the_long_deadline_and_waits_out_limits(self):
        self.ask("quick one", "c-bg")
        self.ask("quick two", "c-fg", background=False)
        (_, bg_left, bg_patient), (_, fg_left, fg_patient) = self.slow.seen
        self.assertGreater(bg_left, ai_service.ASK_DEADLINE)
        self.assertTrue(bg_patient)
        self.assertLessEqual(fg_left, ai_service.ASK_DEADLINE)
        self.assertFalse(fg_patient)

    def test_the_user_keeps_chatting_meanwhile(self):
        self.assertEqual(self.ask("slow one", "c-1").status_code, 202)
        # A new question in the same chat, as usual: answered, and the first one is not cancelled.
        self.assertEqual(self.ask("what is the status of APIKIT-2", "c-2", background=False).json()["answer"],
                         "answer to what is the status of APIKIT-2")
        self.slow.release.set()
        self.wait_done("c-1")
        self.assertEqual(self.get("c-1").json()["answer"], "answer to slow one")

    def test_delete_stops_it(self):
        self.ask("slow one", "c-del")
        self.assertEqual(self.client.delete("/ask/c-del", headers=KEY).status_code, 204)
        with self.assertRaises(Exception):
            self.wait_done("c-del")
        self.assertEqual(self.get("c-del").status_code, 409)

    def test_only_the_asker_can_read_it(self):
        self.ask("quick one", "c-own")
        self.assertEqual(self.get("c-own", employee="someone-else").status_code, 404)
        self.assertEqual(self.get("never-asked").status_code, 404)

    def test_a_retry_with_the_same_id_is_the_same_question(self):
        self.ask("slow one", "c-retry")
        self.assertEqual(self.ask("slow one", "c-retry").status_code, 202)
        self.assertEqual(len([q for q, _, _ in self.slow.seen if q == "slow one"]), 1)

    def test_retry_with_changed_scope_is_refused(self):
        self.assertEqual(self.ask("slow one", "retry-scope").status_code, 202)
        self.assertEqual(self.ask("slow one", "retry-scope", allowedProjects=[]).status_code, 409)
        self.assertEqual(len(self.slow.seen), 1)

    def test_at_most_two_at_once_per_person(self):
        self.ask("slow one", "c-a")
        self.ask("slow two", "c-b")
        self.assertEqual(self.ask("slow three", "c-c").status_code, 429)

    def test_a_refused_question_is_refused_at_once(self):
        reply = self.client.post("/ask", headers={**KEY, "X-Correlation-Id": "c-403"},
                                 json={**BODY, "background": True, "featureAuthorization": None})
        self.assertEqual(reply.status_code, 403)

    def test_finished_answers_are_kept_for_a_while_only(self):
        self.ask("quick one", "c-old")
        self.wait_done("c-old")
        with mock.patch.object(ai_service, "BACKGROUND_KEEP_SECONDS", 0):
            ai_service._jobs["c-old"].finished_at = time.monotonic() - 1
            self.assertEqual(self.get("c-old").status_code, 404)


if __name__ == "__main__":
    unittest.main()
