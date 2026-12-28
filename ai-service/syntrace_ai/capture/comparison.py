"""A comparison connects only to one approved test room and never posts results."""

import json

from .backend import Backend
from .evaluation import Report
from .routing import Router
from .worker import Capture


class ComparisonBackend(Backend):
    def __init__(self, client, meeting):
        super().__init__(client)
        self.meeting = meeting

    async def request(self, method, path, **kwargs):
        prefix = self.meeting + "/capture/"
        if not (
            (method == "GET" and path.startswith("active?"))
            or (method == "POST" and path == prefix + "connect")
            or (method == "GET" and path in (prefix + "policy", prefix + "drain-policy"))
        ):
            raise ValueError("Outside comparison scope")
        return await super().request(method, path, **kwargs)

    async def active(self):
        rooms = await super().active()
        return {k: v for k, v in rooms.items() if k == self.meeting}


class ComparisonCapture(Capture):
    def __init__(self, backend, room, rtc, providers):
        self.report = Report(providers)
        route = Router(providers, compare=True, report=self.report, meeting=backend.meeting)
        super().__init__(backend, room, rtc, route)

    async def run(self):
        complete = False
        try:
            complete = await super().run()
            return complete
        finally:
            print(
                json.dumps(
                    {
                        "event": "stt_comparison",
                        "fullyFlushed": complete is True,
                        "providers": self.report.summary(),
                    }
                ),
                flush=True,
            )
