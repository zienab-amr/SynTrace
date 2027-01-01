"""ElevenLabs STT for one live room. Keep normal policy and transcript receipts."""
import re

from .backend import Backend, guid


class TrialBackend(Backend):
    def __init__(self, client, meeting):
        super().__init__(client)
        self.meeting = guid(meeting)

    def check_journal(self, journal):
        # The exclusive leader holds the existing journal. Filtering discovery
        # would otherwise make other rooms appear to have ended on this run.
        if journal.db.execute(
            "SELECT 1 FROM capture WHERE meeting <> ? LIMIT 1", (self.meeting,)
        ).fetchone():
            raise RuntimeError("Other capture work pending. Keep the original journal.")

    async def active(self):
        rooms = await super().active()
        return {k: v for k, v in rooms.items() if k == self.meeting}

    async def request(self, method, path, **kwargs):
        prefix = self.meeting + "/capture/"
        if not (
            (method == "GET" and re.fullmatch(r"active\?page=[1-9][0-9]*&pageSize=50", path))
            or (method == "GET" and path in (prefix + "policy", prefix + "drain-policy"))
            or (method == "POST" and path in (
                prefix + "connect", prefix + "complete", self.meeting + "/transcript"
            ))
        ):
            raise ValueError("Outside approved trial room")
        return await super().request(method, path, **kwargs)
