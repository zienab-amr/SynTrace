"""Fast lab regression checks. Do not open any network connection."""

import io
import os
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import AsyncMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import probe
from samples import verify


class Checks(unittest.IsolatedAsyncioTestCase):
    def test_technical_terms(self):
        terms = " ".join(probe.TERMS).replace("logout", "log out")
        english = "On the general principles of art, Mr. Quilter writes with equal lucidity."
        self.assertEqual(
            probe.score(f"فيه {terms} {english}"),
            {"technicalTerms": 12, "englishMarkers": 6, "arabicPresent": True,
             "technicalHits": [1] * 12, "englishPhraseMatched": True, "egyptianMarkers": 0},
        )
        self.assertEqual(probe.score("Lookout بUG FIKS push staging server 1")["technicalTerms"], 3)

    def test_english_markers_are_not_a_sentence(self):
        result = probe.score("عنده استيعاب أفضل بصراحة general principles art writes equal lucidity")
        self.assertEqual(result["englishMarkers"], 6)
        self.assertFalse(result["englishPhraseMatched"])
        self.assertEqual(result["egyptianMarkers"], 4)
        self.assertEqual(result["technicalHits"], [0] * 12)

    def test_integrity(self):
        with self.assertRaises(ValueError):
            verify(b"unknown audio", probe.WAV_HASHES["plus7"])

    async def test_modified_sample_prevents_both_connections(self):
        with (
            patch.object(probe, "run_sample") as send,
            patch.object(Path, "read_bytes", return_value=b"corrupt"),
            self.assertRaises(ValueError),
        ):
            await probe.run(FIXTURES, live=True)
        send.assert_not_called()

    async def test_no_key(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(probe, "run_sample") as send:
            with redirect_stdout(io.StringIO()):
                self.assertEqual(await probe.run(FIXTURES, live=True), 2)
            send.assert_not_called()

    async def test_loopback_ignores_environment(self):
        with (
            patch.dict(os.environ, {"ELEVENLABS_API_KEY": "sentinel"}),
            patch.object(probe, "run_sample", return_value={"complete": True}) as send,
            redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(await probe.run(FIXTURES), 0)
            self.assertEqual(send.await_count, 2)
            for call in send.await_args_list:
                self.assertEqual(call.args[1], "offline")
                self.assertTrue(call.kwargs["simulation"])

    async def test_fails_closed_and_hides_values(self):
        output = io.StringIO()
        with (
            patch.dict(os.environ, {"ELEVENLABS_API_KEY": "sentinel"}),
            patch.object(
                probe, "run_sample", return_value={"complete": False, "error": "auth_error"}
            ) as send,
            redirect_stdout(output),
        ):
            self.assertEqual(await probe.run(FIXTURES, live=True), 1)
            send.assert_awaited_once()
        self.assertNotIn("sentinel", output.getvalue())
        self.assertIn("auth_error", output.getvalue())

    async def test_reject_other_destinations(self):
        with self.assertRaises(ValueError):
            async with probe.Meter().socket("wss://example.invalid"):
                self.fail("Unapproved destination")

    async def test_ignore_empty_partials(self):
        ws = AsyncMock()
        ws.recv.side_effect = [
            '{"message_type":"partial_transcript","text":""}',
            '{"message_type":"partial_transcript","text":"hello"}',
        ]
        meter = probe.Meter()
        with patch.object(probe, "Direct") as socket:
            socket.return_value.__aenter__.return_value = ws
            async with meter.socket(
                "wss://api.elevenlabs.io/v1/speech-to-text/realtime?test"
            ) as client:
                await client.send("dummy")
                await client.recv()
                self.assertIsNone(meter.first_ms)
                await client.recv()
                self.assertIsNotNone(meter.first_ms)


if __name__ == "__main__":
    FIXTURES = Path(sys.argv.pop(1))
    unittest.main()
