"""Test room isolation with synthetic identifiers and a temporary journal."""
import asyncio
from types import SimpleNamespace
from uuid import uuid4

import httpx
import pytest

from syntrace_ai.capture.recovery import Journal
from syntrace_ai.capture.settings import Plan
from syntrace_ai.capture.trial import TrialBackend


TARGET, OTHER = str(uuid4()), str(uuid4())
TRIAL = dict(STT_MODE="elevenlabs-trial", STT_PROVIDER="elevenlabs", ELEVENLABS_API_KEY="fixture",
             STT_TRIAL_FREE_CONFIRMED="1", STT_CLOUD_ALLOWLIST="elevenlabs",
             STT_TRIAL_MEETING_ID=TARGET)


def test_trial_never_downgrades_to_normal_capture():
    assert Plan.parse(TRIAL) == Plan("elevenlabs-trial", ("elevenlabs",), TARGET)
    with pytest.raises(ValueError):
        Plan.parse(TRIAL, replay=True)
    for values in (
        {"STT_TRIAL_MEETING_ID": ""}, {"STT_TRIAL_MEETING_ID": "invalid"},
        {"STT_TRIAL_MEETING_ID": "0" * 32}, {"ELEVENLABS_API_KEY": ""},
        {"STT_TRIAL_FREE_CONFIRMED": ""}, {"STT_TRIAL_FREE_CONFIRMED": "0"},
        {"STT_PROVIDER": "local"}, {"STT_CLOUD_ALLOWLIST": ""},
        {"STT_CLOUD_ALLOWLIST": "elevenlabs,soniox"},
        {"STT_MODE": "normal"}, {"STT_MODE": "compare"}, {"STT_PROVIDER": "deepgram"},
        {"STT_CLOUD_ALLOWLIST": "soniox"}, {"STT_FALLBACK": "soniox"},
        {"STT_COMPARE_PROVIDERS": "deepgram,local"}, {"STT_COMPARE_APPROVED": "1"},
        {"STT_COMPARE_MEETING_ID": OTHER},
    ):
        with pytest.raises(ValueError):
            Plan.parse(TRIAL | values)


@pytest.mark.parametrize("pending", [False, True])
def test_trial_leaves_foreign_journal_entries_alone(tmp_path, pending):
    journal = Journal(tmp_path / "state")
    try:
        api = TrialBackend(None, TARGET)
        journal.start(SimpleNamespace(meeting=TARGET, worker=str(uuid4())))
        api.check_journal(journal)
        journal.start(SimpleNamespace(meeting=OTHER, worker=str(uuid4())))
        if pending:
            journal.finish(OTHER, True)
        before = journal.db.execute("SELECT * FROM capture").fetchall()
        with pytest.raises(RuntimeError):
            api.check_journal(journal)
        assert before == journal.db.execute("SELECT * FROM capture").fetchall()
    finally:
        journal.db.close()


def test_only_target_discovered_and_only_trial_operations_reach_backend():
    async def check():
        calls = []

        def respond(req):
            calls.append(req.url.path)
            if req.url.path.endswith("/active"):
                page = int(req.url.params["page"])
                row = dict(meetingId=OTHER if page == 1 else TARGET, startedAtUtc="2026-01-01T00:00:00Z")
                return httpx.Response(200, json=dict(page=page, hasMore=page == 1, items=[row]))
            return httpx.Response(200, json={})

        async with httpx.AsyncClient(base_url="http://test", transport=httpx.MockTransport(respond)) as client:
            api = TrialBackend(client, TARGET)
            assert list(await api.active()) == [TARGET]
            for method, suffix in (
                ("GET", "capture/policy"), ("GET", "capture/drain-policy"),
                ("POST", "capture/connect"), ("POST", "capture/complete"), ("POST", "transcript")
            ):
                with pytest.raises(ValueError):
                    await api.request(method, OTHER + "/" + suffix)
                await api.request(method, TARGET + "/" + suffix)
            for path in ("active?extra=1", TARGET + "/capture/../transcript", TARGET + "/publish"):
                with pytest.raises(ValueError):
                    await api.request("GET", path)
            assert len(calls) == 7
    asyncio.run(check())
