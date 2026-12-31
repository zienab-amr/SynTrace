"""Offline latency shortcuts must be at least as strict about evidence as model output."""
import json
import os
from unittest import TestCase
from unittest.mock import Mock, patch

from syntrace_ai.meetings import live_cues as cues, live_review, session


class LocalCueTests(TestCase):
    def test_elapsed_time_and_units(self):
        approved = "Invite links must expire after 24 hours."
        self.assertTrue(cues.changed_limit("Invite links must now expire after 2 hours.", approved))
        for new in ("Invite links must expire after 24 hours.", "Invite links must expire after 2 days.",
                    "Invite links must not expire after 2 hours.", "Reset links must expire after 2 hours.",
                    "Invite links must expire after 2 hours?", "Invite links must expire after 2.5 hours."):
            with self.subTest(new=new):
                self.assertFalse(cues.changed_limit(new, approved))

    def test_no_spurious_conflict_on_archived_and_ambiguous_requirements(self):
        prev = dict(type="requirement", text="Share links must expire after 6 hours.", status="archived")
        now = "Share links must expire after 5 hours."
        self.assertIsNone(cues.suggest(now, {"R1": prev}))
        prev["status"] = "active"
        self.assertIsNone(cues.suggest(now, {"R1": prev, "R2": prev}))
        self.assertEqual(cues.suggest(now, {"R2": prev})["ref"], "R2")

    def test_missing_recipient_can_be_in_context(self):
        line = "The service must automatically send renewal reminders."
        self.assertEqual(cues.suggest(line, {})["kind"], "missing")
        self.assertIsNone(cues.suggest(line, {}, ["Renewal reminders go to subscribers every Monday."]))
        self.assertIsNone(cues.suggest(line[:-1] + " to subscribers every Monday.", {}))
        self.assertIsNone(cues.suggest("We might automatically send renewal reminders.", {}))

    def test_new_evidence_can_change_an_answer(self):
        question = "How much time do we have for the rollout?"
        claim = "We have three days for the rollout."
        self.assertEqual(cues.duration_answer(question, [claim])["answer_quote"], claim)
        self.assertIsNone(cues.duration_answer(question, [claim, "The rollout was postponed."]))
        self.assertIsNone(cues.duration_answer(question, ["We have three days for testing."]))
        self.assertIsNone(cues.duration_answer(question, ["We have three days for the rollout if approved."]))
        self.assertIsNone(cues.suggest("We already shipped the dashboard.", {
            "T1": {"type": "ticket", "text": "The dashboard was released."}}))

    def test_distinct_evidence_and_replay(self):
        lines = ["Mira: I am unsure whether offline edits should wait or fail.",
                 "Rami: We have one hour to deploy without testing."]
        model = Mock(side_effect=AssertionError("Unexpected extra decode"))
        svc = session.LiveSessions(Mock(), model, lambda *_: [], lambda *_: [])
        state = dict(status="live", uid="live", project_key="P", keys=[], suggestions=[])
        svc._load = lambda *_: state
        with patch.dict(os.environ, MEETING_SESSION_PROVIDER="ollama", MEETING_LOCAL_CUES="1"):
            result = svc.assist(None, "s", "\n".join(lines), offset=4)
            self.assertEqual([(s["kind"], s["lines"]) for s in result["suggestions"]],
                             [("ask_client", [5]), ("risk", [6])])
            state.update(keys=[r["id"] for r in result["suggestions"]])
            self.assertEqual(svc.assist(None, "s", "\n".join(lines), offset=4)["suggestions"], [])

    def test_uncovered_turn_uses_full_model(self):
        model = Mock(return_value='{"suggestions":[]}')
        svc = session.LiveSessions(Mock(), model, lambda *_: [], lambda *_: [])
        svc._load = lambda *_: dict(status="live", uid="live", project_key="P")
        with patch.dict(os.environ, MEETING_SESSION_PROVIDER="ollama", MEETING_LOCAL_CUES="1"):
            svc.assist(None, "s", "Lee: We have one hour to deploy without testing.\n"
                                   "Mac: The production freeze was already lifted.", offset=0)
            model.assert_called_once()
            self.assertIn("production freeze", model.call_args.args[0])


class ReuseTests(TestCase):
    def setUp(self):
        quote = "Our service must automatically email renewal reminders."
        self.text = "Client: " + quote
        self.card = dict(cues.suggest(quote, {}), id="a", quote=quote, lines=[1])
        self.source = dict(text=self.text, segment_ids=["seg"], tenant_id="org", project_key="X",
                           source_id="live-x", source_type="online", capture_incomplete=False, live_session=True)

    def test_coverage_is_all_or_nothing(self):
        self.assertTrue(live_review.covered(self.text, [self.card]))
        for text, cards, dismissed in (
                (self.text, [], []), (self.text, [self.card], ["a"]),
                (self.text, [self.card, self.card], []),
                (self.text, [dict(self.card, lines=[2])], []),
                (self.text, [dict(self.card, text="Different")], []),
                (self.text + "\nLee: Hold this until April.", [self.card], [])):
            with self.subTest(text=text, cards=cards):
                self.assertIsNone(live_review.covered(text, cards, dismissed))

    def test_capture_boundaries(self):
        query = Mock(return_value=[dict(cards=[json.dumps(self.card)], dismissed=[])])
        validate = lambda raw, index: (raw, None)
        for change in (dict(capture_incomplete=True), dict(segment_ids=[]), dict(live_session=False),
                       dict(source_type="note")):
            self.assertIsNone(live_review.open_items({**self.source, **change}, query, validate))
        query.assert_not_called()
        item, = live_review.open_items(self.source, query, validate)
        self.assertEqual(query.call_args.kwargs, dict(tenant="org", project="X", source="live-x", n=1))
        self.assertEqual(item["clarity"], "unclear")
        self.assertTrue(item["needs_review"])
        self.assertEqual(item["clarify_question"], self.card["text"])
        self.assertIsNone(live_review.open_items(self.source, query, lambda *_: (None, "bad evidence")))


class ArabicCueTests(TestCase):
    def test_egyptian_arabic_pair_order_and_citations(self):
        examples = [
            ("مش عارف نختار الدفع كاش ولا بالبطاقة؟", "ask_client", None),
            ("محتاجين نبعت تلقائيا تقارير المبيعات.", "missing", None),
            ("لازم ينتهي رابط الدعوة بعد ٦٠ دقيقة.", "conflict", "invite"),
            ("نرجع للسؤال المفتوح عن طرق الدفع.", "reminder", "methods"),
            ("هننقل بيانات العملاء من غير باك اب.", "risk", None),
            ("نزلنا الإصدار على الإنتاج الأسبوع اللي فات.", "unverified", None),
        ]
        history = [dict(uid="invite", text="لازم ينتهي رابط الدعوة بعد ١٥ دقيقة.", status="active")]
        questions = [dict(uid="methods", text="إيه طرق الدفع المتاحة؟")]
        with patch.dict(os.environ, MEETING_SESSION_PROVIDER="ollama", MEETING_LOCAL_CUES="1"):
            for i in range(0, len(examples), 2):
                for order in (1, -1):
                    pair = examples[i:i+2][::order]
                    svc = session.LiveSessions(Mock(), Mock(side_effect=AssertionError("Unexpected decode")),
                                               lambda *_: history, lambda *_: questions)
                    svc._load = lambda *_: dict(status="live", uid="live", project_key="P")
                    text = "\n".join(f"Speaker {n}: {case[0]}" for n, case in enumerate(pair))
                    rows = svc.assist(None, "s", text, offset=i)["suggestions"]
                    self.assertEqual(len(rows), 2)
                    for n, (row, (quote, kind, uid)) in enumerate(zip(rows, pair, strict=True), i + 1):
                        self.assertEqual((row["quote"], row["kind"], row["lines"]), (quote, kind, [n]))
                        self.assertEqual((row.get("ref") or {}).get("uid"), uid)

    def test_ambiguous_reminders_and_qualified_claims_need_context(self):
        refs = {"Q1": dict(type="open_question", text="إيه طرق الدفع للعميل؟"),
                "Q2": dict(type="open_question", text="إيه طرق الدفع للشركة؟")}
        for spoken in ["نرجع للسؤال المفتوح عن طرق الدفع.", "نرجع للسؤال المفتوح عن تاريخ الإصدار.",
                       "محتاجين نبعت تلقائيا تقارير المبيعات للمدير كل يوم.",
                       "لو نزلنا الإصدار امبارح.", "مش هننقل بيانات العملاء من غير باك اب."]:
            self.assertIsNone(cues.suggest(spoken, refs), spoken)
        self.assertIsNone(cues.duration_answer("How long do we have for the rollout?",
                                              ["We have three days for the rollout or two weeks with approval."]))


class CandidateTests(TestCase):
    def test_empty_project_does_not_embed_but_resolves_explicit_tickets(self):
        from syntrace_ai.meetings import meeting_agent as agent
        rows = [dict(text="Keep the export working", links=[{"key": "DEMO-1"}]), dict(text="Which team?")]
        with (patch("syntrace_ai.graph.semantic_search._load_vectors", return_value=[]),
              patch.object(agent, "earlier_items", return_value=[]),
              patch.object(agent, "ticket_details", return_value={"DEMO-1": {}}) as tickets):
            context = object()
            embed = Mock(side_effect=AssertionError("No semantic candidates"))
            result = agent.find_candidates(rows, context, "DEMO", "source", embed=embed)
            self.assertIn("DEMO-1", result)
            tickets.assert_called_once_with({"DEMO-1"}, context)
            self.assertEqual([i["candidate_keys"] for i in rows], [["DEMO-1"], []])
            self.assertTrue(all(not i["candidate_earlier"] for i in rows))
            embed.assert_not_called()
