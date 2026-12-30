"""Offline regression checks for the six-case evaluator and the speech budget."""
import asyncio
import json
import sys
import unittest
from contextlib import asynccontextmanager
from pathlib import Path
from unittest.mock import AsyncMock, patch

import copilot

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "stt_lab"), str(HERE.parents[1] / "ai-service")]
import turns
from syntrace_ai.meetings.session import KINDS, check, memory_block


class RubricTests(unittest.TestCase):
    def test_all_live_types_need_evidence_and_ignore_repeats(self):
        refs, _ = memory_block(
            [dict(uid="lab-log", text="Audit logs must be retained for 90 days.")],
            [dict(uid="lab-pay", text="Which payment methods should checkout support?")], scoped=True)
        self.assertEqual(set(KINDS), {case[1] for case in copilot.CASES})
        known = set()
        for line, kind, *_ in copilot.CASES:
            source = "Client: " + line
            label = {"reminder": "Q1", "conflict": "R1"}.get(kind)
            item = dict(kind=kind, text="Please confirm the exact requirement.", quote=line, ref=label)
            result = check([item], source, refs, known)
            self.assertEqual([(s["kind"], s["lines"]) for s in result], [(kind, [1])])
            self.assertFalse(check([item], source, refs, known))
            if label:
                self.assertFalse(check([item], source, {}, set()))
                self.assertFalse(check([dict(item, ref="T76")], source, refs, set()))
            if kind != "reminder":
                self.assertFalse(check([dict(item, quote="A different meeting about pets.")], source, refs, set()))

    def test_current_turn_and_reference_required(self):
        examples = ["Ask whether to suspend the account.", "Who receives the sales reports?",
                    "The previous policy says 90 days.", "Ask about payment methods.",
                    "Confirm delivery before relying on it.", "The migration may miss the deadline."]
        refs = {"conflict": {"type": "requirement", "id": "lab-log"},
                "reminder": {"type": "open_question", "id": "lab-pay"}}
        for n, (case, example) in enumerate(zip(copilot.CASES, examples, strict=True), 1):
            quote, kind = case[:2]
            row = dict(kind=kind, text=example, quote=quote, lines=[n], ref=refs.get(kind))
            segments = {n: quote}
            self.assertTrue(copilot.judge(row, case, segments), kind)
            for change in (dict(lines=[n + 1]), dict(kind="other"), dict(quote="invented"), dict(text="unrelated")):
                self.assertFalse(copilot.judge({**row, **change}, case, segments), (kind, change))
            # A second segment by the same speaker cannot stand in for the quote.
            same_mic = {**segments, n + 1: "Something unrelated."}
            self.assertFalse(copilot.judge(dict(row, lines=[n + 1]), case, same_mic))
            self.assertFalse(copilot.judge(dict(row, quote=None, lines=[]), case, segments))
            self.assertFalse(copilot.judge(dict(row, lines=[n, n]), case, segments))
            if kind in refs or kind == "unverified":
                wrong = dict(type="requirement", id="wrong")
                self.assertFalse(copilot.judge(dict(row, ref=wrong), case, segments))


class Ticket:
    def __init__(self):
        self.commits = asyncio.Queue()
        self.sent = 0

    @asynccontextmanager
    async def socket(self, url, **options):
        yield self

    async def send(self, packet):
        self.sent += 1
        if json.loads(packet)["commit"]:
            self.commits.put_nowait(json.dumps(dict(message_type="committed_transcript", text="Turn")))

    async def recv(self):
        return await self.commits.get()


class BudgetTests(unittest.IsolatedAsyncioTestCase):
    async def test_two_tickets_open_distinct_streams_with_an_actual_overlap(self):
        people = [{"participantIdentity": mic} for mic in ("one", "two")]
        route = turns.Turns("fixture", people)
        packets = [asyncio.Queue(), asyncio.Queue()]
        outputs = [AsyncMock(), AsyncMock()]

        async def audio(queue):
            while (packet := await queue.get()) is not None:
                yield packet
                queue.task_done()

        async def play(index, track, payload):
            if any(payload):
                for n in range(10):
                    await packets[index].put((bytes([64, 2]) * 320, 20 * (n + 1)))
                await packets[index].join()
                await asyncio.sleep(1.05)

        tickets = [Ticket(), Ticket()]
        mint = AsyncMock(side_effect=[(ticket, None) for ticket in tickets])
        jobs = [asyncio.create_task(mic.run(audio(packets[i]), outputs[i], lambda: True))
                for i, mic in enumerate(route.mics.values())]
        try:
            await asyncio.gather(*(m.connected.wait() for m in route.mics.values()))
            with patch.object(turns, "issue", new=mint), patch.object(copilot, "report", create=True):
                times = await copilot.speak_pair((0, 1), people, route, [(0, None), (1, None)],
                                                 [b"one", b"two"], play)
                self.assertEqual(len(times), 2)
                self.assertEqual(mint.await_count, 2)
                self.assertEqual(route.used, 2)
                for i in range(2):
                    self.assertEqual(tickets[i].sent, 11)
                    outputs[i].assert_awaited_once()
        finally:
            for queue in packets:
                await queue.put(None)
            await asyncio.gather(*jobs)

    async def test_single_use_no_idle_audio(self):
        controller = turns.Turns("fixture", [{"participantIdentity": "mic"}])
        microphone = controller.mics["mic"]
        emit = AsyncMock()
        packets = asyncio.Queue()
        async def audio():
            while (value := await packets.get()) is not None:
                yield value
                packets.task_done()
        task = asyncio.create_task(microphone.run(audio(), emit, lambda: True))
        await microphone.connected.wait()
        ticket = Ticket()
        with patch.object(turns, "issue", new=AsyncMock(return_value=(ticket, None))) as mint:
            async with controller.turn("mic"):
                for i in range(10):
                    await packets.put((bytes([64, 2]) * 320, 20 * (i + 1)))
                await packets.join()
            self.assertEqual(ticket.sent, 11)
            mint.assert_awaited_once_with("fixture", max_seconds=16)
            emit.assert_awaited_once()
            await packets.put((bytes(640), 230))
            await packets.join()
            self.assertEqual(ticket.sent, 11)
            controller.used = 6
            with self.assertRaises(RuntimeError):
                async with controller.turn("mic"):
                    self.fail()
            self.assertEqual(mint.await_count, 1)
        await packets.put(None)
        await task


class BilingualTests(unittest.TestCase):
    def test_panel_replay_contains_only_display_fields(self):
        state = dict(transcriptSequence=4, analyzedSequence=4, isBusy=False, meetingId="private",
                     worker="private", suggestions=[dict(id="private", done=False, lines=[3],
                     text="Which date?", kind="missing", quote="This week", ref=dict(id="private", text="date"))])
        frame, = copilot.project_states([state])
        self.assertEqual(frame["meetingId"], "demo")
        self.assertEqual(frame["suggestions"][0]["quote"], "This week")
        self.assertNotIn("private", json.dumps(frame))

    def test_out_of_order_is_fine_but_wrong_mic_or_dropped_language_fails(self):
        from mixed import ARABIC
        content = "نحتاج إلى تقارير المبيعات The system should automatically email sales reports."
        rows = [{"participantId": "b", "sequenceNumber": 1, "text": content},
                {"participantId": "a", "sequenceNumber": 2, "text": "إغلاق الحساب or delete the account?"}]
        parts = copilot.paired_evidence(rows, {"a": 0, "b": 1})
        row = dict(kind="missing", lines=[1], text="Who should get these reports?", quote=content)
        self.assertEqual(copilot.paired_score(1, parts[1], [row], ARABIC), (True, True, True))
        self.assertFalse(copilot.paired_score(1, parts[0], [row], ARABIC)[2])
        self.assertFalse(copilot.paired_score(1, parts[1], [dict(row, lines=[2])], ARABIC)[2])
        self.assertFalse(copilot.paired_score(1, {1: "email sales reports"}, [row], ARABIC)[0])
        with self.assertRaises(RuntimeError):
            copilot.paired_evidence(rows[1:], {"a": 0, "b": 1})
        with self.assertRaises(RuntimeError):
            copilot.paired_evidence(rows, {"a": 0})
