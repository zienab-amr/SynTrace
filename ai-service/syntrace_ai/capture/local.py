"""Offline Faster Whisper on bounded utterances, one CPU inference at a time."""

import asyncio
from pathlib import Path

from .cloud import language
from .delivery import Rejected
from .routing import Unavailable
from .speech import Timeline


class LocalWhisper:
    def __init__(self, directory):
        path = Path(directory)
        if not all((path / name).is_file() for name in ("model.bin", "tokenizer.json", "config.json")):
            raise ValueError("Incomplete local CTranslate2 model")
        from faster_whisper import WhisperModel

        self.model = WhisperModel(
            str(path.resolve()), device="cpu", compute_type="int8", cpu_threads=2, local_files_only=True
        )
        self.slot = asyncio.Semaphore(1)

    def decode(self, pcm):
        import numpy as np

        audio = np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768
        parts, meta = self.model.transcribe(
            audio,
            beam_size=1,
            temperature=0.0,
            task="transcribe",
            condition_on_previous_text=False,
            no_repeat_ngram_size=4,
        )
        text = "".join(p.text for p in parts).strip()
        return text, language(text, [meta.language])

    async def recognize(self, pcm, allowed):
        await self.slot.acquire()
        if not allowed():
            self.slot.release()
            raise Rejected("No longer authorized")
        # Cancelling the await cannot interrupt native inference. Hold the slot
        # until it really finishes, discard its output on cancellation.
        future = asyncio.get_running_loop().run_in_executor(None, self.decode, pcm)

        def release(done):
            self.slot.release()
            if not done.cancelled():
                done.exception()

        future.add_done_callback(release)
        try:
            return await asyncio.shield(future)
        except Exception:
            raise Unavailable("Local inference failed") from None

    async def run(self, packets, emit, allowed):
        queue = asyncio.Queue(maxsize=2)
        clock = Timeline()

        async def segment():
            buf = bytearray()
            gap = 0
            begin = None
            async for pcm, end in packets:
                clock.append(pcm, end)
                quiet = max(map(abs, memoryview(pcm).cast("h"))) < 328
                if begin is None:
                    if quiet:
                        continue
                    begin = clock.samples - len(pcm) // 2
                buf.extend(pcm)
                gap = gap + len(pcm) if quiet else 0
                if gap >= 22400 or len(buf) >= 12 * 32000:
                    await submit(buf, begin, gap)
                    buf.clear()
                    begin = None
                    gap = 0
            if buf:
                await submit(buf, begin, gap)
            await queue.put(None)

        async def submit(buf, begin, gap):
            stop = max(begin + 1, clock.samples - gap // 2)
            start_ms = clock.at(begin // 16)
            stop_ms = clock.at(stop // 16, right=True)
            try:
                queue.put_nowait((bytes(buf), start_ms, stop_ms))
            except asyncio.QueueFull:
                raise Unavailable("Local decoder overloaded") from None

        async def decode():
            while True:
                item = await queue.get()
                if item is None:
                    return
                pcm, start, end = item
                text, lang = await self.recognize(pcm, allowed)
                if text:
                    await emit(start, end, text, lang)

        tasks = [asyncio.create_task(segment()), asyncio.create_task(decode())]
        try:
            await asyncio.gather(*tasks)
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
