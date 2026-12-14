"""One capture supervisor per deployment. No track is subscribed by default."""
import asyncio
import logging
import time

import httpx

log = logging.getLogger(__name__)


class Capture:
    def __init__(self, backend, room, rtc, transcribe, max_speakers=12):
        self.backend, self.room, self.rtc = backend, room, rtc
        self.media = rtc.Room()
        self.transcribe = transcribe
        self.max_speakers = max_speakers
        self.policy = None
        self.slots = {}
        self.pending = set()
        self.closed = asyncio.Event()
        self.changed = asyncio.Event()
        self.reconnecting = False
        self.retry_at = {}

    def drop(self, identity):
        entry = self.slots.pop(identity, None)
        if entry:
            _, pub, _, task = entry
            if task:
                task.cancel()
            try:
                pub.set_subscribed(False)
            except Exception:
                self.closed.set()

    def suspend(self, *_):
        self.policy = None
        for identity in list(self.slots):
            self.drop(identity)
        self.changed.set()

    def stop(self, *_):
        self.closed.set()
        self.suspend()

    def wake(self, *_):
        self.changed.set()

    def removed(self, *args):
        identity = args[-1].identity
        slot = self.slots.get(identity)
        if slot and (len(args) == 1 or args[-2] is slot[1]):
            self.drop(identity)
        self.wake()

    def muted(self, participant, publication):
        self.removed(publication, participant)

    def pause(self, *_):
        self.reconnecting = True
        self.suspend()

    def resume(self, *_):
        self.reconnecting = False
        self.wake()

    def valid(self, grant, pub, track):
        entry = self.slots.get(grant.identity)
        return (self.policy is not None and time.monotonic() < self.policy.expires
                and self.policy.grants.get(grant.identity) == grant and not self.closed.is_set()
                and entry is not None and entry[0] is grant and entry[1] is pub and entry[2] is track
                and not pub.muted and pub.track is track)

    async def consume(self, grant, pub, track):
        owner = asyncio.current_task()

        def authorized():
            return self.valid(grant, pub, track) and self.slots[grant.identity][3] is owner

        if not authorized():
            return
        stream = self.rtc.AudioStream(track, sample_rate=16000, num_channels=1, capacity=50)
        try:
            await self.transcribe(self.backend, self.room, grant, stream, authorized,
                                  lambda: self.policy.offset())
        finally:
            await stream.aclose()

    def finished(self, task):
        self.pending.discard(task)
        if not task.cancelled() and task.exception():
            log.warning("Speaker stream stopped: %s", type(task.exception()).__name__)
        for identity, entry in list(self.slots.items()):
            if entry[3] is task:
                self.drop(identity)
                self.retry_at[identity] = time.monotonic() + 2
        self.wake()

    def reconcile(self, policy):
        if self.closed.is_set() or self.reconnecting:
            return
        if time.monotonic() >= policy.expires:
            self.suspend()
            return
        self.policy = policy
        desired = {}
        for person in self.media.remote_participants.values():
            identity = person.identity
            if identity not in policy.grants or len(desired) >= self.max_speakers:
                continue
            for pub in person.track_publications.values():
                if (pub.kind == self.rtc.TrackKind.KIND_AUDIO and not pub.muted
                        and pub.source == self.rtc.TrackSource.SOURCE_MICROPHONE):
                    desired[identity] = pub
                    break
        for identity, (grant, pub, track, _) in list(self.slots.items()):
            if (desired.get(identity) is not pub or grant != policy.grants.get(identity)
                    or (track is not None and pub.track is not track)):
                self.drop(identity)
                desired.pop(identity, None)  # never reuse a track across consent epochs
        for identity, pub in desired.items():
            if self.retry_at.get(identity, 0) > time.monotonic():
                continue
            grant = policy.grants[identity]
            if identity not in self.slots:
                self.retry_at.pop(identity, None)
                self.slots[identity] = (grant, pub, None, None)
                pub.set_subscribed(True)
            if pub.track is not None and self.slots[identity][3] is None:
                task = asyncio.create_task(self.consume(grant, pub, pub.track))
                self.pending.add(task)
                self.slots[identity] = (grant, pub, pub.track, task)
                task.add_done_callback(self.finished)

    async def run(self):
        for event in ("participant_connected", "track_published", "track_subscribed", "track_unmuted"):
            self.media.on(event, self.wake)
        for event in ("participant_disconnected", "track_unpublished", "track_unsubscribed"):
            self.media.on(event, self.removed)
        self.media.on("disconnected", self.stop)
        self.media.on("track_muted", self.muted)
        self.media.on("reconnecting", self.pause)
        self.media.on("reconnected", self.resume)
        try:
            opts = self.rtc.RoomOptions(auto_subscribe=False)
            async with asyncio.timeout(15):
                await self.media.connect(self.room.server, self.room.token, options=opts)
            if self.media.local_participant.identity != self.room.identity:
                raise ValueError("worker identity mismatch")
            while not self.closed.is_set():
                self.changed.clear()
                if self.reconnecting:
                    await self.changed.wait()
                    continue
                try:
                    async with asyncio.timeout(1.2):
                        policy = await self.backend.policy(self.room)
                except Exception as exc:
                    self.suspend()
                    if isinstance(exc, httpx.HTTPStatusError) and exc.response.status_code in (401, 403, 404, 409):
                        return
                    log.warning("Capture policy unavailable: %s", type(exc).__name__)
                    await asyncio.sleep(0.5)
                    continue
                if not self.changed.is_set():
                    self.reconcile(policy)
                try:
                    await asyncio.wait_for(self.changed.wait(), 0.5)
                except TimeoutError:
                    pass
        finally:
            self.stop()
            await asyncio.gather(*self.pending, return_exceptions=True)
            await self.media.disconnect()


async def supervise(backend, factory, limit=4, interval=2):
    if limit < 1:
        raise ValueError("invalid meeting limit")
    jobs = {}

    async def run_one(meeting, started):
        try:
            await factory(await backend.connect(meeting, started)).run()
        except Exception as exc:
            log.warning("Room capture stopped: %s", type(exc).__name__)

    try:
        while True:
            jobs = {k: v for k, v in jobs.items() if not v.done()}
            try:
                active = await backend.active()
            except Exception as exc:
                log.warning("Discovery unavailable: %s", type(exc).__name__)
                # Each existing room has its own independently expiring policy.
            else:
                for meeting, task in jobs.items():
                    if meeting not in active:
                        task.cancel()
                for meeting, started in active.items():
                    if len(jobs) >= limit:
                        break
                    if meeting not in jobs:
                        jobs[meeting] = asyncio.create_task(run_one(meeting, started))
            await asyncio.sleep(interval)
    finally:
        for task in jobs.values():
            task.cancel()
        await asyncio.gather(*jobs.values(), return_exceptions=True)
