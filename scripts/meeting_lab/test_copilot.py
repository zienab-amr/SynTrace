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
