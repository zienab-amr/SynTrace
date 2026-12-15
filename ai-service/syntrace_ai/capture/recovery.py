"""Durable completion outbox. No media, participant text or credentials."""
import asyncio
import logging
import sqlite3
import time

import httpx

log = logging.getLogger(__name__)


class Journal:
    def __init__(self, path):
        self.db = sqlite3.connect(path)
        self.db.execute("""CREATE TABLE IF NOT EXISTS capture(
            meeting TEXT PRIMARY KEY, worker TEXT NOT NULL, flushed INTEGER,
            due REAL NOT NULL, until_ts REAL NOT NULL, attempts INTEGER NOT NULL)""")

    def pending(self, meeting):
        return self.db.execute(
            "SELECT 1 FROM capture WHERE meeting=? AND flushed IS NOT NULL", (meeting,)
        ).fetchone() is not None

    def start(self, room):
        previous = self.db.execute("SELECT flushed FROM capture WHERE meeting=?", (room.meeting,)).fetchone()
        if previous and previous[0] is not None:
            raise RuntimeError("completion pending")
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO capture VALUES(?,?,NULL,0,0,0)",
                            (room.meeting, room.worker))
        return previous is not None

    def finish(self, meeting, flushed):
        with self.db:
            self.db.execute("UPDATE capture SET flushed=?,until_ts=0 WHERE meeting=? AND flushed IS NULL",
                            (int(flushed is True), meeting))

    async def pump(self, backend, active, running):
        rows = self.db.execute("SELECT * FROM capture WHERE due <= ? ORDER BY due LIMIT 1000",
                               (time.time(),)).fetchall()
        for meeting, _, flushed, *_ in rows:
            if meeting not in running and meeting not in active and flushed is None:
                self.finish(meeting, False)
        # Limit eligible sends, so active rooms cannot crowd out ended rooms.
        pending = []
        for row in self.db.execute("SELECT * FROM capture WHERE flushed IS NOT NULL AND due <= ? ORDER BY due",
                                   (time.time(),)):
            if row[0] not in active and row[0] not in running:
                pending.append(row)
                if len(pending) == 16:
                    break
        await asyncio.gather(*(self.send(backend, *row) for row in pending))

    async def send(self, backend, meeting, worker, flushed, due, until, attempts):
        # Removal can precede meeting end by hours. Start the budget only
        # on first eligible delivery, including unattempted legacy rows.
        if attempts == 0:
            until = time.time() + 80
        retry = False
        try:
            async with asyncio.timeout(4):
                incomplete = await backend.complete(meeting, worker, bool(flushed))
            log.info("capture_incomplete" if incomplete else "capture_sealed")
        except httpx.HTTPStatusError as exc:
            code = exc.response.status_code
            retry = code in (408, 409, 429) or code >= 500
            if not retry:
                log.error("completion_denied")
        except (httpx.TransportError, TimeoutError, ValueError, TypeError, KeyError):
            retry = True
        with self.db:
            if retry and time.time() < until and attempts < 20:
                self.db.execute("UPDATE capture SET due=?,until_ts=?,attempts=attempts+1 WHERE meeting=?",
                                (time.time()+min(4, 2**attempts), until, meeting))
            else:
                if retry:
                    log.error("completion_retry_exhausted")
                self.db.execute("DELETE FROM capture WHERE meeting=?", (meeting,))
