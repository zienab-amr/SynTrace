"""One capture supervisor per deployment. No track is subscribed by default."""
import asyncio
import logging
import time

import httpx

log = logging.getLogger(__name__)


class Drain(asyncio.Event):
    cutoff = None

    def __init__(self):
        super().__init__()
        self.ready = asyncio.Event()
        self.ready.set()
        self.submission = asyncio.Lock()
        self.confirmed = None
        self.updated = asyncio.Event()

    def confirm(self, through):
        self.confirmed = through
        self.updated.set()
        self.updated = asyncio.Event()

    async def within_policy(self, end):
        # A mic can deliver more PCM while End is closing the SFU. Only
        # release frames through a server-confirmed time, never guess a cutoff.
        while not self.is_set() and self.confirmed is not None and end > self.confirmed:
            await self.updated.wait()
        return not self.is_set() or self.cutoff is None or end <= self.cutoff


class Capture:
    def __init__(self, backend, room, rtc, transcribe, max_speakers=12):
        self.backend, self.room, self.rtc = backend, room, rtc
        self.media = rtc.Room()
        self.transcribe = transcribe
        self.drain_budget = min(45, getattr(transcribe, "drain_timeout", 12) + 3)
        self.max_speakers = max_speakers
        self.policy = None
        self.slots = {}
        self.pending = set()
        self.detached = set()
        self.closed = asyncio.Event()
        self.changed = asyncio.Event()
        self.reconnecting = False
        self.retry_at = {}
        self.closing = Drain()
        self.incomplete = False
        self.disconnected = False
        self.rejoin_blocked = False
        self.on_removal = None
        self.shutting_down = False

    def shutdown(self):
        self.shutting_down = True
        self.changed.set()

    def offline(self, reason=None, *_):
        self.disconnected = True
        codes = self.rtc.DisconnectReason
        if reason in (codes.ROOM_CLOSED, codes.ROOM_DELETED):
            # Freeze pending PCM synchronously. Only the backend can authorize
            # a final drain, even when the provider socket is still opening.
            if not self.closing.is_set():
                self.closing.ready.clear()
            self.wake()
            return
        if reason in (codes.PARTICIPANT_REMOVED, codes.DUPLICATE_IDENTITY):
            self.rejoin_blocked = True
        self.incomplete = True
        self.stop()
        if self.rejoin_blocked and self.on_removal:
            self.on_removal()

    async def drain(self, active=False):
        # Freeze new input before obtaining the final allowlist and server cutoff.
        self.closing.ready.clear()
        try:
            policy = await self.backend.policy(self.room, drain=not active)
        except Exception:
            self.suspend()
            return False
        if self.closed.is_set() or (active and self.disconnected):
            self.suspend()
            return False
        self.policy = policy
        self.closing.cutoff = policy.offset() if active else policy.cutoff
        for identity, (grant, _, _, task) in list(self.slots.items()):
            if policy.grants.get(identity) != grant or task is None:
                self.drop(identity)
                self.incomplete = True
        self.closing.set()
        self.closing.confirm(self.closing.cutoff)
        self.closing.ready.set()
        try:
            async with asyncio.timeout(self.drain_budget):
                while self.pending:
                    _, pending = await asyncio.wait(self.pending.copy(), timeout=0.5)
                    if pending:
                        fresh = await self.backend.policy(self.room, drain=not active)
                        if fresh.cutoff != policy.cutoff:
                            return False
                        self.policy = fresh
                        for identity, (grant, _, _, _) in list(self.slots.items()):
                            if fresh.grants.get(identity) != grant:
                                self.drop(identity)
                return not self.incomplete and not self.closed.is_set()
        except Exception:
            return False

    def drop(self, identity):
        self.detached.discard(identity)
        entry = self.slots.pop(identity, None)
        if entry:
            _, pub, _, task = entry
            if task and not task.done():
                self.incomplete = True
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
            self.freeze_track(identity)
        self.wake()

    def freeze_track(self, identity):
        # LiveKit may detach every track before reporting ROOM_DELETED.
        # Pause delivery synchronously. Only a backend-authorized drain can
        # finish this track. An active room discards it at the next policy.
        if not self.closing.is_set():
            self.detached.add(identity)
            self.closing.ready.clear()
            self.wake()

    def muted(self, participant, publication):
        slot = self.slots.get(participant.identity)
        if slot and slot[1] is publication:
            self.drop(participant.identity)
        self.wake()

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
                and (self.closing.is_set() or (grant.identity not in self.detached and not pub.muted and pub.track is track)))

    async def consume(self, grant, pub, track):
        owner = asyncio.current_task()

        def authorized():
            return self.valid(grant, pub, track) and self.slots[grant.identity][3] is owner

        if not authorized():
            return
        stream = self.rtc.AudioStream(track, sample_rate=16000, num_channels=1, capacity=50)

        async def frames():
            async for event in stream:
                if grant.identity in self.detached or self.closing.is_set():
                    break
                yield event
            # EOF may precede both the unsubscribe and room-close callbacks.
            # Keep the provider alive without accepting another audio frame.
            self.freeze_track(grant.identity)
            await self.closing.wait()

        try:
            return await self.transcribe(self.backend, self.room, grant, frames(), authorized,
                                         lambda: self.policy.offset(), self.closing)
        finally:
            await stream.aclose()

    def finished(self, task):
        self.pending.discard(task)
        if task.cancelled() or task.exception() or task.result() is not True:
            self.incomplete = True
        if not task.cancelled() and task.exception():
            log.warning("Speaker stream stopped: %s", type(task.exception()).__name__)
        for identity, entry in list(self.slots.items()):
            if entry[3] is task:
                self.drop(identity)
                self.retry_at[identity] = time.monotonic() + 2
        self.wake()

    def reconcile(self, policy):
        if self.closed.is_set() or self.reconnecting or self.disconnected:
            return
        if time.monotonic() >= policy.expires:
            self.suspend()
            return
        self.policy = policy
        desired = {}
        for person in self.media.remote_participants.values():
            identity = person.identity
            if identity not in policy.grants:
                continue
            for pub in person.track_publications.values():
                if (pub.kind == self.rtc.TrackKind.KIND_AUDIO and not pub.muted
                        and pub.source == self.rtc.TrackSource.SOURCE_MICROPHONE):
                    if len(desired) >= self.max_speakers:
                        self.incomplete = True
                    else:
                        desired[identity] = pub
                    break
        for identity, (grant, pub, track, _) in list(self.slots.items()):
            if (identity in self.detached or desired.get(identity) is not pub or grant != policy.grants.get(identity)
                    or (track is not None and pub.track is not track)):
                self.drop(identity)
                desired.pop(identity, None)  # never reuse a track across consent epochs
        self.closing.confirm(int(policy.checked * 1000))
        self.closing.ready.set()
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
        self.media.on("disconnected", self.offline)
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
                if self.shutting_down and not self.disconnected:
                    await self.drain(active=True)
                    return None
                if self.reconnecting and not self.disconnected:
                    try:
                        await asyncio.wait_for(self.changed.wait(), 5)
                    except TimeoutError:
                        return None
                    continue
                try:
                    async with asyncio.timeout(1.2):
                        policy = await self.backend.policy(self.room)
                except Exception as exc:
                    if self.closed.is_set():
                        return None
                    if isinstance(exc, httpx.HTTPStatusError) and exc.response.status_code == 409:
                        return await self.drain()
                    self.incomplete = True
                    self.suspend()
                    if self.disconnected or isinstance(exc, httpx.HTTPStatusError) and exc.response.status_code in (401, 403, 404):
                        return
                    log.warning("Capture policy unavailable: %s", type(exc).__name__)
                    await asyncio.sleep(0.5)
                    continue
                if self.disconnected:
                    return None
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


async def supervise(backend, factory, limit=4, interval=2, *, journal=None, stop=None, heartbeat=None):
    if limit < 1:
        raise ValueError("invalid meeting limit")
    jobs = {}
    rooms = {}
    removed = {}
    stop = stop or asyncio.Event()

    async def run_one(meeting, started):
        try:
            room = await backend.connect(meeting, started)
            if stop.is_set():
                return
            resumed = journal.start(room) if journal else False
            rooms[meeting] = factory(room)
            if journal and isinstance(rooms[meeting], Capture):
                rooms[meeting].on_removal = lambda: journal.finish(meeting, False)
            result = await rooms[meeting].run()
            if journal and result is not None:
                journal.finish(meeting, result and not resumed)
        except Exception as exc:
            log.warning("Room capture stopped: %s", type(exc).__name__)
        finally:
            capture = rooms.pop(meeting, None)
            if getattr(capture, "rejoin_blocked", False):
                removed[meeting] = started

    try:
        while not stop.is_set():
            jobs = {k: v for k, v in jobs.items() if not v.done()}
            try:
                active = await backend.active()
            except Exception as exc:
                log.warning("Discovery unavailable: %s", type(exc).__name__)
                # Each existing room has its own independently expiring policy.
            else:
                # Discovery omits ending rooms. Let their policy poll trigger drain.
                if journal:
                    await journal.pump(backend, active, jobs)
                for meeting in list(removed):
                    if active.get(meeting) != removed[meeting]:
                        del removed[meeting]
                if heartbeat:
                    heartbeat()
                for meeting, started in active.items():
                    if len(jobs) >= limit:
                        break
                    if meeting not in jobs and meeting not in removed and not stop.is_set():
                        if journal and journal.pending(meeting):
                            continue
                        jobs[meeting] = asyncio.create_task(run_one(meeting, started))
            try:
                await asyncio.wait_for(stop.wait(), interval)
            except TimeoutError:
                pass
    finally:
        if stop.is_set() and jobs and not asyncio.current_task().cancelling():
            for capture in list(rooms.values()):
                capture.shutdown()
            budget = max((getattr(c, "drain_budget", 15) for c in rooms.values()), default=15)
            await asyncio.wait(jobs.values(), timeout=budget+5)
        for task in jobs.values():
            task.cancel()
        await asyncio.gather(*jobs.values(), return_exceptions=True)
