"""Real SFU + SynTrace capture. Speech is a reference unless explicitly enabled."""
import asyncio
import io
import json
import logging
import os
import sys
import wave
from dataclasses import replace
from pathlib import Path

import httpx
from livekit import rtc

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "stt_lab"), str(HERE.parents[1] / "ai-service")]
from probe import score
from samples import WAV_HASHES, verify
from syntrace_ai.capture.backend import Backend
from syntrace_ai.capture.cloud import ElevenLabs
from syntrace_ai.capture.routing import Router
from syntrace_ai.capture.worker import Capture
from token_replay import issue

SERVER = "http://127.0.0.1:18993"
RTC = "ws://127.0.0.1:7880"
REFERENCE = (
    "هيكون عنده استيعاب أفضل. ولكن إحنا بصراحة الأربع سنين هم ممطوطين أوي. إنت ممكن تـ compress.",
    "We agreed that users must be able to download invoices as PDF files. Nora will test PDF downloads by Friday. CSV export is out of scope.",
    "فيه bug غريب في الـ system بيعمل log out للـ users، لازم نعمل له fix في أسرع وقت. "
    "لازم نعمل push للـ code على staging server الأول عشان نعمل testing كويس قبل الـ release.",
)


def report(**data):
    print("LAB", json.dumps(data, separators=(",", ":")), flush=True)


def clips(path):
    raw = verify((path / "original.wav").read_bytes(), WAV_HASHES["original"])
    with wave.open(io.BytesIO(raw)) as f:
        pcm = f.readframes(f.getnframes())
    english = (path / "english.pcm").read_bytes()
    if not 6 * 32000 < len(english) < 13 * 32000 or len(english) % 2:
        raise ValueError("Bad English sample")
    # The fourth track is a public English distractor. It must never be subscribed.
    return [pcm[:6100 * 32], english, pcm[12600 * 32:27350 * 32], pcm[6540 * 32:12200 * 32]]


async def publish(client, sample):
    source = rtc.AudioSource(16000, 1, queue_size_ms=200)
    track = rtc.LocalAudioTrack.create_audio_track("mic", source)
    opts = rtc.TrackPublishOptions(source=rtc.TrackSource.SOURCE_MICROPHONE)
    await client.local_participant.publish_track(track, opts)
    return source, track, bytes(8000) + sample + bytes(5120)


async def play(source, track, data):
    for pos in range(0, len(data), 640):
        pcm = data[pos:pos + 640].ljust(640, b"\0")
        await source.capture_frame(rtc.AudioFrame(pcm, 16000, 1, 320))
    await source.wait_for_playout()


class ObservedBackend(Backend):
    async def request(self, method, path, **kwargs):
        try:
            result = await super().request(method, path, **kwargs)
        except (Exception, asyncio.CancelledError) as exc:
            report(route=path.split("/")[-1], failure=type(exc).__name__,
                   code=exc.response.status_code if isinstance(exc, httpx.HTTPStatusError) else 0)
            raise
        if path.endswith("/transcript"):
            report(receipts=len(result["items"]), accepted=sum(i["status"] == "accepted" for i in result["items"]))
        return result

    async def policy(self, room, *, drain=False):
        result = await super().policy(room, drain=drain)
        if drain:
            report(drainGrants=len(result.grants), cutoff=result.cutoff is not None)
        return result


class Speech:
    def __init__(self, index, ticket):
        self.i, self.ticket, self.ms, self.signal = index, ticket, 0, 0

    async def run(self, packets, emit, allowed):
        async def measure():
            async for pcm, end in packets:
                self.ms += len(pcm) // 32
                self.signal += max(map(abs, memoryview(pcm).cast("h"))) > 300
                if self.ms > 24000 or not allowed():
                    raise RuntimeError("Audio limit")
                yield pcm, end

        if self.ticket is not None:
            return await ElevenLabs("single-use", socket=self.ticket.socket).run(measure(), emit, allowed)
        # Rehearsal: require decoded non-silent media, inject known captions only.
        start = None
        async for pcm, end in measure():
            if start is None:
                start = end - len(pcm) // 32
        if self.signal < 75:
            raise RuntimeError("No voice")
        # Reproduce the two mixed-language finals observed with the live provider.
        # Keep each caption within the audio window of this consenting participant.
        if self.i == 2:
            first, second = REFERENCE[self.i].split(". ", 1)
            boundary = start + (end - start) // 2
            await emit(start, boundary, first + ".", "mul")
            await emit(boundary, end, second, "mul")
            return
        await emit(start, end, REFERENCE[self.i], ["ar", "en", "mul"][self.i])


class Routes:
    def __init__(self, people, tickets):
        self.ids = [p["participantIdentity"] for p in people[:3]]
        self.tickets = tickets
        self.used = {}

    async def __call__(self, backend, room, grant, *args):
        i = self.ids.index(grant.identity)
        if i in self.used:
            raise RuntimeError("No repeat streams")
        speech = self.used[i] = Speech(i, self.tickets[i])
        try:
            async with asyncio.timeout(32):
                result = await Router({"elevenlabs" if speech.ticket else "fixture": speech})(backend, room, grant, *args)
            report(mic=i, delivered=result)
            return result
        except (Exception, asyncio.CancelledError) as e:
            report(mic=i, stopped=type(e).__name__)
            raise


async def call(c, folder, live):
    data = clips(folder)
    key = os.environ.pop("ELEVENLABS_API_KEY", "").strip()
    if bool(key) != live:
        raise RuntimeError("Unexpected credential state")
    api = ObservedBackend(c)
    report(stage="start", live=live)
    r = (await c.post("/fixture/start")).raise_for_status().json()
    mid = r["id"]
    people = [(await c.post(f"/fixture/join/{i}/{mid}")).raise_for_status().json() for i in range(4)]
    if [p["transcriptionConsent"] for p in people] != [True, True, True, False]:
        raise ValueError("Consent")
    active = await api.active()
    room = await api.connect(mid, active[mid])
    room = replace(room, server=RTC)
    grants = (await api.policy(room)).grants
    routes = Routes(people, [None] * 3)
    if len(set(routes.ids)) != 3 or set(grants) != set(routes.ids):
        raise ValueError("Invalid grants")
    clients = [rtc.Room() for _ in people]
    worker = Capture(api, room, rtc, routes)
    worker.media.on("disconnected", lambda reason: report(disconnect=int(reason)))
    task = None
    try:
        report(stage="join", grants=len(grants))
        for client, person in zip(clients, people):
            await client.connect(RTC, person["participantToken"], options=rtc.RoomOptions(auto_subscribe=False))
            if client.local_participant.identity != person["participantIdentity"]:
                raise RuntimeError("Identity")
        if live:
            # Three single-use sessions, 96 seconds total at most. No retries.
            for i in range(3):
                ticket, reason = await issue(key, max_seconds=32)
                if ticket is None:
                    report(stage="ticket", reason=reason)
                    raise RuntimeError("No ticket")
                routes.tickets[i] = ticket
            key = None
        task = asyncio.create_task(worker.run())
        tracks = [await publish(client, sample) for client, sample in zip(clients, data)]
        async with asyncio.timeout(16):
            while len(routes.used) != 3 or len(worker.media.remote_participants) != 4:
                if task.done():
                    raise RuntimeError("Capture ended")
                await asyncio.sleep(0.1)
        denied = worker.media.remote_participants[people[3]["participantIdentity"]]
        if set(worker.slots) != set(routes.ids) or not denied.track_publications or any(
                p.subscribed or p.track for p in denied.track_publications.values()):
            raise RuntimeError("Unexpected subscription")
        report(stage="media", participants=4, subscriptions=len(worker.slots), deniedSubscribed=False)
        duration = max(len(t[2]) for t in tracks)
        async def timed(track):
            await asyncio.sleep((duration - len(track[2])) / 32000)
            await play(*track)
        await asyncio.gather(*(timed(t) for t in tracks))
        await asyncio.sleep(0.33)
        report(stage="end", activeSlots=len(worker.slots), impaired=worker.incomplete)
        (await c.post("/fixture/end/" + mid)).raise_for_status()
        flushed = await asyncio.wait_for(task, 19)
        incomplete = await api.complete(mid, room.worker, flushed is True)
        report(stage="sealed", flushed=flushed, incomplete=incomplete)
        rows = (await c.get("/fixture/segments/" + mid)).raise_for_status().json()
        if not {s["participantId"] for s in rows} <= {p["participantId"] for p in people[:3]}:
            raise RuntimeError("Unexpected participant")
        for i, p in enumerate(people):
            parts = [s["text"] for s in rows if s["participantId"] == p["participantId"]]
            words = " ".join(parts)
            result = score(words)
            english = "".join(ch.lower() for ch in words if ch.isalpha())
            report(mic=i, segments=len(parts), egyptian=result["egyptianMarkers"], tech=result["technicalTerms"],
                   english=[int(word in english) for word in ("invoice", "pdf", "nora", "test", "friday", "csv", "outofscope")])
        if not rows:
            raise RuntimeError("Empty meeting")
        (folder / "id").write_text(mid)
        if incomplete or flushed is not True or len({s["participantId"] for s in rows}) != 3:
            raise RuntimeError("Incomplete capture")
    finally:
        for i, speech in routes.used.items():
            meter = speech.ticket
            report(mic=i, ms=speech.ms, voicedFrames=speech.signal, firstMs=meter.first_ms if meter else None,
                   error=meter.error if meter else None)
        if task and not task.done():
            worker.stop()
            await asyncio.gather(task, return_exceptions=True)
        for client in clients:
            await client.disconnect()


async def main():
    async with httpx.AsyncClient(base_url=SERVER, headers={"X-Internal-Api-Key": os.environ["LAB_INTERNAL"]},
                                 timeout=40, trust_env=False) as c:
        async with asyncio.timeout(90):
            await call(c, Path(sys.argv[1]), sys.argv[2] == "live")


if __name__ == "__main__":
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(main())
    except Exception as e:
        report(failed=type(e).__name__, status=e.response.status_code if isinstance(e, httpx.HTTPStatusError) else 0)
        sys.exit(1)
