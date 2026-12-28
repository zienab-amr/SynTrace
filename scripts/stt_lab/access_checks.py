"""Offline checks for the access probe."""

import json
import sys
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_access as access


class AccessChecks(unittest.IsolatedAsyncioTestCase):
    async def test_malformed(self):
        with (
            patch.object(access.httpx, "AsyncClient") as client,
            patch.object(access, "Direct") as sock,
        ):
            for bad in ("", "one two", "token=value", '"quoted"', "a\nb"):
                self.assertEqual(await access.check(bad), {"credential": "check_format"})
            sock.assert_not_called()
            client.assert_not_called()

    async def test_limited_tier_check_does_not_block_speech_only_key(self):
        for message, expected in [
            (
                {"message_type": "auth_error", "error": "Unusual activity detected"},
                "free_access_restricted",
            ),
            ({"message_type": "session_started"}, "ready"),
            (
                {"message_type": "auth_error", "error": "Missing permission speech_to_text"},
                "permission",
            ),
            ({"message_type": "auth_error", "error": "other"}, "auth_unspecified"),
        ]:
            with (
                patch.object(access.httpx, "AsyncClient") as client,
                patch.object(access, "Direct") as sock,
            ):
                client.return_value.__aenter__.return_value.get = AsyncMock(
                    return_value=Mock(
                        status_code=401, json=lambda: {"detail": {"status": "missing_permissions"}}
                    )
                )
                ws = sock.return_value.__aenter__.return_value
                ws.recv = AsyncMock(return_value=json.dumps({**message, "sensitive": "hidden"}))
                response = await access.check("sentinel")
                self.assertEqual(response, {"subscription": "permission", "scribe": expected})
                ws.send.assert_not_called()
                ws.recv.assert_awaited_once()

    async def test_no_retry_if_unusable(self):
        with (
            patch.object(access.httpx, "AsyncClient") as client,
            patch.object(access, "Direct") as sock,
        ):
            for reason, expected in [
                ("invalid_api_key", "invalid_key"),
                ("key expired", "expired"),
                ("unusual activity", "free_access_restricted"),
            ]:
                response = Mock(status_code=401)
                response.json.return_value = {"detail": reason}
                client.return_value.__aenter__.return_value.get = AsyncMock(return_value=response)
                self.assertEqual(await access.check("sentinel"), {"subscription": expected})
            sock.assert_not_called()


if __name__ == "__main__":
    unittest.main()
