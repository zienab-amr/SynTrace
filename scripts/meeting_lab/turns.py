"""One bounded Scribe connection per speaking turn, with no audio sent during AI waits."""
import asyncio
from contextlib import asynccontextmanager

from syntrace_ai.capture.cloud import ElevenLabs
from syntrace_ai.capture.routing import Router
from token_replay import issue


class Microphone:
    def __init__(self):
        self.connected = asyncio.Event()
        self.inbox = None

    async def run(self, packets, emit, allowed):
        if self.connected.is_set():
            raise RuntimeError("Unexpected reconnect")
        self.emit, self.allowed = emit, allowed
        self.connected.set()
        async for packet in packets:
            if self.inbox is not None:
                self.inbox.put_nowait(packet)

    @asynccontextmanager
    async def speaking(self, ticket, *, extended=False):
        if not self.connected.is_set() or not self.allowed():
            raise RuntimeError("Microphone not authorized")
        ready = asyncio.Event()
        queue = asyncio.Queue(maxsize=100)

        async def read():
            duration = 0
            ready.set()
            while True:
                packet = await queue.get()
                if packet is None:
                    return
                duration += len(packet[0])
                if duration > (23 if extended else 12) * 32000:
                    raise RuntimeError("Speech budget reached")
                yield packet

        cloud = ElevenLabs("single-use", socket=ticket.socket)
        stream = asyncio.create_task(cloud.run(read(), self.emit, self.allowed))
        opened = asyncio.create_task(ready.wait())
        try:
            async with asyncio.timeout(28 if extended else 16):
                await asyncio.wait([stream, opened], return_when=asyncio.FIRST_COMPLETED)
                if stream.done():
                    await stream
                    raise RuntimeError("No session")
                self.inbox = queue
                yield
                self.inbox = None
                queue.put_nowait(None)
                await stream
        finally:
            self.inbox = None
            opened.cancel()
            stream.cancel()
            await asyncio.gather(opened, stream, return_exceptions=True)


class Turns:
    def __init__(self, key, speakers, *, extended=False):
        self.extended = extended
        self.key = key
        self.mics = {person["participantIdentity"]: Microphone() for person in speakers}
        self.used = 0
        self.issue_lock = asyncio.Lock()

    async def __call__(self, backend, room, grant, *args):
        return await Router({"elevenlabs": self.mics[grant.identity]})(backend, room, grant, *args)

    @asynccontextmanager
    async def turn(self, identity):
        if self.used >= (48 if self.extended else 6):
            raise RuntimeError("No more speech sessions permitted")
        mic = self.mics[identity]
        if not mic.connected.is_set() or not mic.allowed():
            raise RuntimeError("No grant")
        self.used += 1
        # Mint tickets in order, as in the simultaneous three-track smoke test.
        # Socket and audio processing still run concurrently and never retry.
        async with self.issue_lock:
            ticket, reason = await issue(self.key, max_seconds=28 if self.extended else 16)
        if not ticket:
            print("LAB ticket declined", reason, flush=True)
            raise RuntimeError("Speech ticket unavailable")
        async with mic.speaking(ticket, extended=self.extended):
            yield
