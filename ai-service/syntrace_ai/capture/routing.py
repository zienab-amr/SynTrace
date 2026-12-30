"""One authorized PCM reader per mic. Independent queues, no audio replay."""

import asyncio
import logging
from collections.abc import AsyncIterator, Awaitable, Callable
from typing import Protocol

from .backend import instant
from .delivery import Rejected, deliver
from .speech import segments
from .worker import Drain

log = logging.getLogger("syntrace_ai.capture")


class Unavailable(Exception):
    """An upstream recognizer failed. No control-plane or delivery errors here."""


class StreamAuthorization:
    """Distinguish a paused policy check from a definitive denial."""

    def __init__(self, closing: Drain, authorized: Callable[[], bool]):
        self.closing = closing
        self.authorized = authorized

    def __call__(self):
        return self.closing.ready.is_set() and self.authorized()

    async def wait_ready(self):
        # Capture cancels this speaker on removal or a failed policy lookup.
        # Recheck the flag if another freeze occurred before this task resumed.
        while not self.closing.ready.is_set():
            await self.closing.ready.wait()


class Provider(Protocol):
    async def run(
        self,
        packets: AsyncIterator[tuple[bytes, int]],
        emit: Callable[[int, int, str, str | None], Awaitable[None]],
        allowed: Callable[[], bool],
    ) -> None:
        """Return only after finalization. Raise Unavailable on a provider outage."""
        ...


class Router:
    def __init__(
        self, providers: dict[str, Provider], *, compare=False, report=None, meeting="", local_timeout=42
    ):
        if not providers or (compare and report is None):
            raise ValueError("Invalid speech route")
        self.providers = providers
        self.compare = compare
        self.report = report
        self.meeting = meeting
        self.drain_timeout = local_timeout if "local" in providers else 12

    async def __call__(self, backend, room, grant, stream, authorized, offset, closing=None):
        if self.meeting and room.meeting != self.meeting:
            raise Rejected("Wrong comparison scope")
        if not authorized():
            return False
        closing = closing or Drain()
        consent = (instant(grant.consent) - room.started) * 1000
        queues = {}
        tasks = set()
        active = {}
        incomplete = False
        choices = iter(self.providers)

        allowed = StreamAuthorization(closing, authorized)

        async def packets(queue, name):
            while True:
                packet = await queue.get()
                if packet is None:
                    return
                pcm, end = packet
                if closing.confirmed is not None and not await closing.within_policy(end):
                    continue
                await allowed.wait_ready()
                if not allowed():
                    raise Rejected("Permission expired")
                if closing.is_set() and end > closing.cutoff:
                    raise Rejected("After cutoff")
                if self.report:
                    self.report.audio(name, len(pcm))
                yield packet

        async def consume(name, queue):
            async def emit(start, end, text, language):
                await allowed.wait_ready()
                if not allowed() or start < consent or (closing.is_set() and end > closing.cutoff):
                    raise Rejected("Outside consent")
                rows = list(segments(room, grant, start, end, text, language))
                if not self.compare:
                    # All mics allocate sequence numbers on the same SQL row.
                    # Queue writes per room, then recheck consent inside deliver.
                    async with closing.submission:
                        await allowed.wait_ready()
                        if closing.is_set() and end > closing.cutoff:
                            raise Rejected("After cutoff")
                        await deliver(backend, room, rows, allowed)
                if self.report:
                    self.report.final(name, text, end, max(0, offset() - end))

            await self.providers[name].run(packets(queue, name), emit, allowed)
            if not closing.is_set():
                raise Unavailable("Premature recognition end")

        def start(name):
            queue = asyncio.Queue(maxsize=100)
            queues[name] = queue
            task = asyncio.create_task(consume(name, queue))
            active[task] = name
            tasks.add(task)

        def failed(name):
            nonlocal incomplete
            incomplete = True
            queues.pop(name, None)
            if self.report:
                self.report.failure(name)
            log.warning("Speech stream unavailable (%s)", name)

        async def capture():
            async for event in stream:
                await closing.ready.wait()
                if closing.is_set() or not authorized():
                    return
                pcm = bytes(event.frame.data)
                end = offset()
                if not pcm or len(pcm) % 2:
                    raise Rejected("Invalid PCM")
                if end - len(pcm) / 32 < consent + 1:
                    continue
                for name, queue in list(queues.items()):
                    if self.compare:
                        # A lagging shadow cannot stall or change another candidate.
                        try:
                            queue.put_nowait((pcm, end))
                        except asyncio.QueueFull:
                            task = next(t for t, n in active.items() if n == name)
                            active.pop(task)
                            task.cancel()
                            failed(name)
                    else:
                        await asyncio.wait_for(queue.put((pcm, end)), 0.4)

        if self.compare:
            for name in self.providers:
                start(name)
        else:
            start(next(choices))
        source = asyncio.create_task(capture())
        finish = asyncio.create_task(closing.wait())
        tasks.update((source, finish))
        try:
            while active:
                done, _ = await asyncio.wait(
                    [source, finish, *active], return_when=asyncio.FIRST_COMPLETED
                )
                if source in done:
                    source.result()
                    if not closing.is_set():
                        return False
                for task in done & active.keys():
                    name = active.pop(task)
                    try:
                        task.result()
                    except Unavailable:
                        failed(name)
                        if not self.compare and not closing.is_set() and allowed():
                            replacement = next(choices, None)
                            if replacement:
                                start(replacement)
                        continue
                    queues.pop(name, None)
                if not allowed() and closing.ready.is_set():
                    return False
                if closing.is_set():
                    source.cancel()
                    await asyncio.gather(source, return_exceptions=True)

                    # Never open a new provider during drain or replay buffered frames.
                    async def flush(task, name):
                        try:
                            async with asyncio.timeout(self.drain_timeout if name == "local" else 12):
                                if not task.done():
                                    await queues[name].put(None)
                                await task
                        except (Unavailable, TimeoutError):
                            failed(name)

                    flushes = [asyncio.create_task(flush(t, n)) for t, n in active.items()]
                    tasks.update(flushes)
                    await asyncio.gather(*flushes)
                    return not incomplete and allowed()
            return False
        except Rejected:
            if not authorized():
                return False
            raise
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
