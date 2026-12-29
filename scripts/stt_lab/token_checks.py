"""No credentials or external service required."""

import sys
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import probe
import token_replay as replay
from syntrace_ai.capture.cloud import ElevenSession


class TokenChecks(unittest.IsolatedAsyncioTestCase):
    async def test_auth_denied_does_not_stream(self):
        meter = replay.TokenMeter("example")
        with patch.object(probe, "Direct") as connect:
            ws = connect.return_value.__aenter__.return_value
            ws.recv = AsyncMock(return_value='{"message_type":"auth_error"}')
            with self.assertRaises(replay.Unavailable):
                async with meter.socket(ElevenSession.url):
                    self.fail("No session")
            ws.send.assert_not_called()
            self.assertEqual(meter.error, "auth_unspecified")

    async def test_token_sent_only_once_after_gate(self):
        meter = replay.TokenMeter("test&value")
        with patch.object(probe, "Direct") as connect:
            ws = connect.return_value.__aenter__.return_value
            ws.recv = AsyncMock(return_value='{"message_type":"session_started"}')
            async with meter.socket(
                ElevenSession.url, additional_headers={"dummy": "sentinel"}
            ) as client:
                self.assertTrue(meter.session)
                await client.send("synthetic packet")
                ws.send.assert_awaited_once()
            with self.assertRaises(replay.Unavailable):
                async with meter.socket(ElevenSession.url):
                    self.fail("Reused token")
            connect.assert_called_once_with(ElevenSession.url + "&token=test%26value")

    async def test_restricted_token(self):
        with patch.object(replay.httpx, "AsyncClient") as client:
            response = Mock(status_code=401)
            response.json.return_value = {
                "detail": {"status": "missing_permissions", "message": "sensitive"}
            }
            post = client.return_value.__aenter__.return_value.post = AsyncMock(
                return_value=response
            )
            self.assertEqual(await replay.issue("sentinel"), (None, "permission"))
            post.assert_awaited_once()
            self.assertEqual(post.await_args.kwargs["params"]["max_session_duration_seconds"], 55)
            await replay.issue("sentinel", max_seconds=32)
            self.assertEqual(post.await_args.kwargs["params"]["max_session_duration_seconds"], 32)
            for invalid in (True, 0, -1, 56, None):
                with self.assertRaises(ValueError):
                    await replay.issue("sentinel", max_seconds=invalid)
            self.assertEqual(post.await_count, 2)

    def test_only_fixed_scope_labels(self):
        for scope in ("speech_to_text", "speech_to_text_realtime", "single_use_token"):
            response = {"detail": {"status": "missing_permissions", "message": "sentinel " + scope}}
            self.assertEqual(replay.token_error(response), "missing_" + scope)
        self.assertEqual(replay.token_error({"message": "invalid api key"}), "invalid_key")
        self.assertEqual(replay.token_error({"status": "missing_permissions", "message": "sentinel"}), "permission")

    async def test_deny_other_destinations(self):
        with self.assertRaises(ValueError):
            async with replay.TokenMeter("example").socket("wss://example.invalid"):
                self.fail("Wrong destination")


if __name__ == "__main__":
    unittest.main()
