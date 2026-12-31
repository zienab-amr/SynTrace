"""Exercise the real live room processor in a disposable lab, using synthetic speech only."""
import asyncio
import base64
import json
import logging
import os
import re
import subprocess
import sys
import time
from contextlib import AsyncExitStack, nullcontext
from dataclasses import replace
from pathlib import Path

# Input, expected category, audible subject, and expected meaning. Only the audio
# crosses the microphone. Never send the rubric, category or reference IDs to the model.
CASES = [
    ("When I say close an account, I am not sure if I mean suspend it or delete it permanently.",
     "ask_client", r"account", r"clos|suspend|delet|permanent"),
    ("We need the system to automatically email sales reports.",
     "missing", r"sales", r"who|recipient|often|frequen|schedule|format|when|receive|time|daily"),
    ("Audit logs must now be deleted after seven days.",
     "conflict", r"audit", r"90|ninety|retain|retention"),
    ("Let's return to the open question about payment methods from our previous meeting.",
     "reminder", r"payment", r"payment|card|cash"),
    ("As we agreed last week, you already delivered our mobile app to the app store.",
     "unverified", r"app", r"record|confirm|verif|evidence|agreement|check|deliver"),
    ("We only have one hour to migrate ten million customer records with zero downtime and no testing.",
     "risk", r"migrat", r"hour|million|migrat|test|downtime"),
]


def voices(folder):
    for i, (words, *_) in enumerate(CASES):
        subprocess.run([sys.executable, "-m", "piper", "-m", "lessac.onnx", "--noise-scale", "0",
                        "--noise-w-scale", "0", "--length-scale", "1.08", "-f", f"{i}.wav"], cwd=folder, input=words,
                       text=True, check=True)
        subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-i", f"{i}.wav",
                        "-ac", "1", "-ar", "16000", "-f", "s16le", f"{i}.pcm"], cwd=folder, check=True)
        if not 32000 < (folder / f"{i}.pcm").stat().st_size < 9 * 32000:
            raise ValueError("Voice length outside the scenario budget")


def seed(context, requirement="Audit logs must be retained for 90 days.",
         question="Which payment methods should checkout support?"):
    from neo4j import GraphDatabase
    with GraphDatabase.driver("bolt://127.0.0.1:7687", auth=None) as driver, driver.session() as db:
        db.run("""
        CREATE (s:Source {uid:'lab-kickoff', tenant_id:$tenant, project_key:$project,
                title:'Kickoff', meeting_date:'2026-01-02', status:'approved'})
        CREATE (s)-[:HAS_ITEM]->(:MeetingItem {uid:'lab-pay', tenant_id:$tenant, project_key:$project,
                status:'approved', type:'open_question', text:$question})
        CREATE (s)-[:HAS_ITEM]->(:MeetingItem {uid:'lab-log-item',tenant_id:$tenant,project_key:$project,
                status:'approved',type:'requirement',text:$requirement})
        CREATE (r:Requirement {uid:'lab-log',tenant_id:$tenant,project_key:$project,
                status:'active',text:$requirement})
        CREATE (r)-[:HAS_CHANGE]->(:Change {uid:'lab-policy', type:'created',
                after:r.text, at:'2026-01-02'})-[:FROM_MEETING]->(s)
        """, tenant=context["company"], project=context["project"].upper(), requirement=requirement, question=question).consume()


def norm(value):
    return "".join(c for c in (value or "").lower() if c.isalnum())


def details(text):
    """Short semantic indicators for synthetic cases. Never log generated text or speech."""
    axes = {"alternatives": r"suspend|delet|temporar|permanent", "audience": r"who|recipient|receive|audience",
            "timing": r"when|often|frequen|schedule|daily|time", "data": r"field|include|content|detail",
            "priorLimit": r"90|ninety", "newLimit": r"\b7\b|seven", "payment": r"pay|checkout|cash|card",
            "verification": r"verif|confirm|record|check|evidence", "delivery": r"app|deliver|stor",
            "constraint": r"hour|million|zero|downtime|test"}
    return [key for key, pattern in axes.items() if re.search(pattern, text, re.I)]


def indicators(text):
    """Only emit matches from a fixed vocabulary of the synthetic test, never free text."""
    vocabulary = ("account", "suspend", "delete", "email", "sales", "report", "reports",
                  "who", "when", "often", "receive", "audit", "logs", "90", "ninety", "7",
                  "seven", "days", "payment", "methods", "mobile", "store", "delivered",
                  "hour", "million", "migrate", "downtime", "testing", "manual", "automatically", "payment", "retry",
                  "inventory", "access", "tokens", "15", "60", "providers", "flutter", "deployed",
                  "production", "backup", "backups", "database", "minutes", "ten", "10", "terabyte")
    words = set(re.findall(r"\w+", text.lower()))
    return [token for token in vocabulary if token in words]


def judge(row, case, segments):
    _, kind, subject, meaning = case
    if row["kind"] != kind or not re.search(meaning, row["text"], re.I):
        return False
    ref = row.get("ref") or {}
    if kind == "conflict" and (ref.get("type"), ref.get("id")) != ("requirement", "lab-log"):
        return False
    if kind == "unverified" and ref:
        return False
    if kind == "reminder" and (ref.get("type"), ref.get("id")) != ("open_question", "lab-pay"):
        return False
    # These six cases each have an explicit spoken trigger, including the
    # reminder. Require the exact cited lines even for multiple segments from
    # the same microphone. Memory-only reminders remain valid outside this test.
    quote = row.get("quote") or ""
    lines = row.get("lines")
    if not (quote and re.search(subject, quote, re.I) and isinstance(lines, list) and lines
            and all(type(n) is int and n in segments for n in lines)
            and lines == sorted(set(lines))):
        return False
    return norm(quote) in norm(" ".join(segments[n] for n in lines))


def project_states(snapshots):
    # This disposable run contains only synthetic speech. Only pass the UI fields
    # through the job output. No headers, participant identities or access tokens.
    projected = []
    for state in snapshots:
        frame = {key: state[key] for key in ("transcriptSequence", "analyzedSequence", "isBusy")}
        frame.update(meetingId="demo", suggestions=[])
        for item in state["suggestions"]:
            row = {key: item.get(key) for key in ("kind", "text", "quote", "lines", "done")}
            row["id"] = str(len(frame["suggestions"]))
            if item.get("ref"):
                row["ref"] = {key: item["ref"].get(key) for key in ("type", "text", "where")}
                row["ref"]["id"] = "lab"
            frame["suggestions"].append(row)
        projected.append(frame)
    return projected


async def render_update(folder, state, index):
    """Deliver the live .NET state to a running Flutter engine before the next wave."""
    ui = folder / "ui"
    path = ui / f"frame-{index}"
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(project_states([state])[0]))
    tmp.replace(path)
    ack = ui / f"ack-{index}"
    started = time.monotonic()
    for _ in range(100):
        if ack.exists() and ack.stat().st_size:
            report(stage="rendered", wave=index+1, kinds=int(ack.read_text()),
                   uiMs=round((time.monotonic()-started)*1000))
            return True
        await asyncio.sleep(.05)
    report(stage="render-timeout", wave=index+1)
    return False


def export_states(folder, snapshots):
    raw = json.dumps(project_states(snapshots), separators=(",", ":"), ensure_ascii=False).encode()
    if len(raw) > 60000:
        raise ValueError("Unexpected replay size")
    (folder / "states").write_text(base64.b64encode(raw).decode())


async def assist(c, mid, cursor):
    async with asyncio.timeout(210):
        while True:
            state = (await c.post("/fixture/assist/" + mid)).raise_for_status().json()
            if state["meetingStatus"] != "Active" or state["error"]:
                report(stage="processor", active=state["meetingStatus"] == "Active",
                       busy=state["isBusy"], error=bool(state["error"]), through=state["analyzedSequence"])
                raise RuntimeError("No live analysis")
            if state["analyzedSequence"] == state["transcriptSequence"] == cursor and not state["isBusy"]:
                return state
            await asyncio.sleep(1)


def paired_evidence(delta, expected):
    """Associate rows by speaker, never by finish order or expected position."""
    split = {i: {} for i in expected.values()}
    for row in delta:
        mic = expected.get(row["participantId"])
        if mic is None:
            raise RuntimeError("Speaker mismatch")
        split[mic][row["sequenceNumber"]] = row["text"]
    if not all(split.values()):
        raise RuntimeError("Missing speaker")
    return split


def paired_score(index, segments, fresh, arabic_terms, cases=CASES):
    case = cases[index]
    words = " ".join(segments.values())
    arabic = bool(re.search(arabic_terms[index], words))
    english = bool(re.search(case[2], words, re.I))
    hits = [r for r in fresh if judge(r, case, segments)]
    return arabic, english, bool(hits)


async def speak_pair(group, people, route, tracks, media, play):
    ready = asyncio.Barrier(len(group))

    async def speak(i):
        mic = i % 3
        async with route.turn(people[mic]["participantIdentity"]) if route else nullcontext():
            async with asyncio.timeout(2.5):
                await ready.wait()
            await play(*tracks[mic][:2], bytes(25600))
            start = time.monotonic()
            await play(*tracks[mic][:2], media[i])
            end = time.monotonic()
            await play(*tracks[mic][:2], bytes(51200))
            return start, end

    async with asyncio.TaskGroup() as tg:
        jobs = {i: tg.create_task(speak(i)) for i in group}
    timings = {i: job.result() for i, job in jobs.items()}
    overlap = min(end for _, end in timings.values()) - max(start for start, _ in timings.values())
    if overlap < 1:
        raise RuntimeError("No meaningful overlap")
    report(stage="overlap", ms=round(overlap*1000), mics=[i % 3 for i in group])
    return timings


async def run(c, folder, live, mixed=False, engineering=False):
    async with AsyncExitStack() as resources:
        return await _meeting(c, folder, live, mixed, engineering, resources)


async def _meeting(c, folder, live, mixed, engineering, resources):
    import httpx
    from call import RTC, ObservedBackend, Capture, Router, rtc, publish, play
    from syntrace_ai.capture.local import LocalWhisper
    key = os.environ.pop("ELEVENLABS_API_KEY", "").strip()
    if bool(key) != live:
        raise RuntimeError("Unexpected credential state")
    cases = CASES
    answer_pattern = r"(?:one|1|an) hour|60 minutes"
    records = {}
    if engineering:
        import technical
        cases, answer_pattern = technical.CASES, technical.ANSWER
        records.update(requirement=technical.APPROVED, question=technical.OPEN)
    media = [(folder / f"{i}.pcm").read_bytes() for i in range(len(cases))]
    if any(not 32000 < len(audio) < 9 * 32000 for audio in media):
        raise ValueError("Invalid media")
    if not live:
        speech = LocalWhisper(folder / "whisper")
    seed((await c.get("/fixture/context")).raise_for_status().json(), **records)
    receipts = {}

    class TimedBackend(ObservedBackend):
        async def request(self, method, path, **kwargs):
            response = await super().request(method, path, **kwargs)
            if path.endswith("/transcript"):
                for receipt in response["items"]:
                    receipts[receipt["sequenceNumber"]] = time.monotonic()
            return response

    api = TimedBackend(c)
    if engineering:
        import realtime
        host_http = await resources.enter_async_context(httpx.AsyncClient(
            base_url=realtime.BASE, timeout=30, trust_env=False))
        headers, refresh = await realtime.login(host_http, "host")
        mid = (await host_http.post("/lab/start", headers=headers)).raise_for_status().json()["id"]
        event = await resources.enter_async_context(realtime.watch(headers, mid))
        await event("Active")
        report(stage="hub", subscribed=True)
    else:
        mid = (await c.post("/fixture/start")).raise_for_status().json()["id"]
    people = [(await c.post(f"/fixture/join/{i}/{mid}")).raise_for_status().json() for i in range(4)]
    active = await api.active()
    room = replace(await api.connect(mid, active[mid]), server=RTC)
    ids = {p["participantIdentity"] for p in people[:3]}
    if [p["transcriptionConsent"] for p in people] != [True, True, True, False] or set((await api.policy(room)).grants) != ids:
        raise RuntimeError("Invalid consent")
    clients = [rtc.Room() for _ in people]
    if live:
        from turns import Turns
        route = Turns(key, people[:3])
    else:
        route = Router({"local": speech})
    worker = Capture(api, room, rtc, route)
    task = None
    seen, hits, cursor = set(), [], 0
    snapshots = []
    try:
        for client, person in zip(clients, people):
            await client.connect(RTC, person["participantToken"], options=rtc.RoomOptions(auto_subscribe=False))
        task = asyncio.create_task(worker.run())
        tracks = [await publish(client, b"") for client in clients]
        async with asyncio.timeout(18):
            while (set(worker.slots) != ids or len(worker.media.remote_participants) != 4
                   or not all(slot[3] for slot in worker.slots.values())
                   or live and not all(m.connected.is_set() for m in route.mics.values())):
                if task.done():
                    raise RuntimeError("Worker stopped")
                await asyncio.sleep(.1)
        denied = worker.media.remote_participants[people[3]["participantIdentity"]]
        if not denied.track_publications or any(p.subscribed or p.track for p in denied.track_publications.values()):
            raise RuntimeError("Unexpected subscription")
        report(stage="started", subscriptions=len(worker.slots), deniedSubscribed=False,
               speech="elevenlabs" if live else "whisper")
        rendered = True
        times_ms = []
        fidelity = []
        visible = []
        if engineering:
            ARABIC = technical.ARABIC
        elif mixed:
            from mixed import ARABIC
        waves = [(0, 1), (2, 3), (4, 5)] if mixed else [(i,) for i in range(len(cases))]
        for group in waves:
            expected = {people[i % 3]["participantId"]: i for i in group}
            if mixed:
                times = await speak_pair(group, people, route if live else None, tracks, media, play)
            else:
                i, = group
                mic = i % 3
                report(stage="speak", case=cases[i][1], mic=mic)
                voice = bytes(25600) + media[i]
                async with route.turn(people[mic]["participantIdentity"]) if live else nullcontext():
                    await play(*tracks[mic][:2], voice)
                    ended = time.monotonic()
                    await play(*tracks[mic][:2], bytes(51200))
                times = {i: (None, ended)}
            async with asyncio.timeout(32):
                while True:
                    if task.done() or worker.incomplete:
                        raise RuntimeError("Capture interruption")
                    rows = (await c.get("/fixture/segments/" + mid)).raise_for_status().json()
                    if set(expected) <= {row["participantId"] for row in rows[cursor:]}:
                        break
                    await asyncio.sleep(.25)
            delta = rows[cursor:]
            parts = paired_evidence(delta, expected)
            if mixed:
                overlap = max(min(a["endOffsetMs"], b["endOffsetMs"]) - max(a["startOffsetMs"], b["startOffsetMs"])
                              for a in delta for b in delta if a["participantId"] != b["participantId"])
                report(stage="persisted-overlap", ms=overlap)
                if overlap < 1000:
                    raise RuntimeError("No confirmed transcript overlap")
            cursor = len(rows)
            received = time.monotonic()
            state = await assist(c, mid, cursor)
            ready_at = time.monotonic()
            if engineering:
                await event("Active", cursor)
                observed = (await host_http.get("/lab/state/" + mid, headers=headers)).raise_for_status().json()
                if observed["suggestions"] != state["suggestions"] or observed["analyzedSequence"] != cursor:
                    raise RuntimeError("Private read does not match committed analysis")
                report(stage="hub-read", through=cursor, ms=round((time.monotonic()-ready_at)*1000))
                state = observed
            snapshots.append(state)
            fresh = [r for r in state["suggestions"] if r["id"] not in seen]
            seen.update(r["id"] for r in fresh)
            for i in group:
                case = cases[i]
                segments = parts[i]
                ended = times[i][1]
                native, transcribed, matched = paired_score(i, segments, fresh, ARABIC if mixed else [""]*len(cases), cases)
                if engineering:
                    score = technical.arabic_fidelity(i, " ".join(segments.values()))
                    fidelity.append(score)
                    report(stage="arabic-caption", expected=case[1], **score)
                hit = native and transcribed and matched
                if hit:
                    hits.append(case[1])
                times_ms.append(round((ready_at-ended)*1000))
                report(stage="live", expected=case[1], through=cursor, mic=i % 3, lines=list(segments),
                       subject=transcribed, arabic=native if mixed else None, passed=hit,
                       heard=indicators(" ".join(segments.values())),
                       receiptMs=round((max(receipts[n] for n in segments)-ended)*1000),
                       speechMs=round((received-ended)*1000), assistMs=round((ready_at-received)*1000),
                       totalMs=times_ms[-1],
                       kinds=[r["kind"] for r in fresh],
                       returned=[dict(kind=r["kind"], lines=r["lines"], ref=(r.get("ref") or {}).get("type"),
                                      signals=details(r["text"]), terms=indicators(r["text"]),
                                      meaning=bool(re.search(case[3], r["text"], re.I)))
                                 for r in fresh if r["kind"] == case[1]])
            if mixed:
                rendered &= await render_update(folder, state, len(snapshots)-1)
                shown = time.monotonic()
                visible.extend(round((shown-times[i][1])*1000) for i in group)
        if visible and rendered:
            report(stage="visible", meanMs=round(sum(visible)/len(visible)), maxMs=max(visible))
        if engineering:
            report(stage="arabic-fidelity", exact=sum(r["exact"] for r in fidelity),
                   total=len(fidelity), wordErrors=sum(r["errors"] for r in fidelity),
                   referenceWords=sum(r["words"] for r in fidelity))
        report(stage="six", hits=hits, count=len(hits), active=True,
               meanMs=round(sum(times_ms)/len(times_ms)), slowestMs=max(times_ms))
        if (live or mixed) and {case[1] for case in cases} <= {r["kind"] for r in snapshots[-1]["suggestions"]}:
            export_states(folder, snapshots)
        question_start = time.monotonic()
        answer = {}
        try:
            answer = (await c.post("/fixture/ask/" + mid)).raise_for_status().json()["answer"] or {}
        except httpx.HTTPStatusError as exc:
            report(stage="ask-error", status=exc.response.status_code)
        answered = bool(re.search(answer_pattern, answer.get("text", ""), re.I)
                        and answer.get("lines") and all(n in segments for n in answer["lines"])
                        and norm(answer.get("quote")) and norm(answer["quote"]) in norm(" ".join(segments.values())))
        report(stage="ask", grounded=answered, ms=round((time.monotonic()-question_start)*1000))
        wrap_start = time.monotonic()
        wrap_ok = False
        try:
            wrap = (await c.post("/fixture/wrap/" + mid)).raise_for_status().json()
            repeated = any(r["id"] in seen for r in wrap["suggestions"])
            wrap_ok = not repeated
            report(stage="wrap", ms=round((time.monotonic()-wrap_start)*1000), extra=len(wrap["suggestions"]), repeated=repeated)
        except httpx.HTTPStatusError as exc:
            report(stage="wrap-error", status=exc.response.status_code)
        if engineering:
            (folder / "end-click").write_text(str(time.monotonic()))
            (await host_http.post("/lab/end/" + mid, headers=headers)).raise_for_status()
            await event("Ended", cursor)
            (await host_http.post("/lab/logout", headers=headers, json={"refreshToken": refresh})).raise_for_status()
            report(stage="hub-ended", through=cursor)
        else:
            (await c.post("/fixture/end/" + mid)).raise_for_status()
        flushed = await asyncio.wait_for(task, 52)
        incomplete = await api.complete(mid, room.worker, flushed is True)
        data = (await c.get("/fixture/segments/" + mid)).raise_for_status().json()
        report(stage="sealed", flushed=flushed, incomplete=incomplete, segments=len(data))
        if incomplete or flushed is not True or data != rows:
            raise RuntimeError("Session not sealed correctly")
        (folder / "copilot-id").write_text(mid)
        return len(hits) == len(cases) and answered and wrap_ok and rendered
    finally:
        if task:
            worker.stop()
            await asyncio.gather(task, return_exceptions=True)
        await asyncio.gather(*(client.disconnect() for client in clients))


def review_for_android(result, folder):
    """One reviewer-authored clarification task, sourced from this synthetic call only.
    A missing schedule isn't an instruction to start implementation.
    """
    frames = json.loads(base64.b64decode((folder / "states").read_text(), validate=True))
    card, = [x for x in frames[-1]["suggestions"] if x["kind"] == "missing" and
             re.search(r"inventory reports?", x["quote"], re.I)]
    report(stage="link", expectedLine=card["lines"], candidates=[
        dict(kind=i["type"], status=i["status"], relation=i.get("relation"), assigned=bool(i.get("owner")),
             lines=i.get("evidenceLines"), sourceMatch=norm(i["evidence"]) in norm(card["quote"]),
             anchored=bool(i.get("evidenceSegments"))) for i in result["items"]
        if re.search("inventory", i["evidence"], re.I) or i["evidenceLines"] == card["lines"]])
    item, = [i for i in result["items"] if i["type"] == "requirement" and i["status"] == "pending"
             and not i.get("owner") and re.search(r"inventory reports?", i["evidence"], re.I)
             and i["evidenceLines"] == card["lines"] and norm(i["evidence"]) in norm(card["quote"])
             and [row["sequenceNumber"] for row in i.get("evidenceSegments", [])] == card["lines"]]
    question = card["text"].strip()
    if not (re.search("who|recipients", question, re.I) and re.search("when|schedul|often", question, re.I)
            and "inventory" in question.lower() and re.fullmatch(r"[A-Za-z ,?'.-]{12,160}", question)
            and item.get("relation") not in ("conflict", "dropped", "existing")):
        raise ValueError("No actionable clarification in review")
    if result["runInfo"].get("extract_route") == "checked-live-open":
        if (item["clarifyingQuestion"] != question or not item["needsReview"] or item["drafts"]
                or item["id"] not in result["scope"]["open"]):
            raise ValueError("The open request became an implementation commitment")
    # Preserve the actual evidence. No connection info, user ids or tokens cross jobs.
    entry = clarification(item["evidence"], card["lines"][0], question)
    (folder / "review").write_text(base64.b64encode(json.dumps(entry).encode()).decode())
    report(stage="handoff", matched=True, line=entry["line"], intent="clarification")


def clarification(evidence, line, question):
    return dict(evidence=evidence, line=line, question=question,
                 title="Confirm recipients and schedule for automated inventory reports",
                 description="The backend should email inventory reports automatically. " + question,
                 acceptance="The client confirms the recipient list and delivery schedule before implementation.")


async def final(c, folder):
    mid = (folder / "copilot-id").read_text()
    started = time.monotonic()
    end = folder / "end-click"
    for turn in range(240):
        state = (await c.post("/fixture/process/" + mid)).raise_for_status().json()
        if turn % 6 == 0:
            report(stage="finalizer", elapsedPolls=turn, error=state["error"], source=bool(state["analysisSourceId"]))
        if state["error"] or state["captureIncomplete"]:
            return False
        if state["status"] == "Completed":
            result = (await c.get("http://127.0.0.1:18000/meetings/" + state["analysisSourceId"],
                                  params=dict(companyId=state["company"], allowedProjects=state["project"]))).raise_for_status().json()
            items = result["items"]
            published = sum(bool(d.get("jiraKey")) for i in items for d in i["drafts"])
            ok = bool(result["status"] == "pending_review" and result.get("summary") and items
                      and not result.get("analysisError") and not published)
            clock = time.monotonic()
            info = result.get("runInfo") or {}
            report(stage="review", passed=ok, summary=bool(result.get("summary")), items=len(items), published=published,
                   ms=round((clock-started)*1000), fromEndMs=round((clock-float(end.read_text()))*1000) if end.exists() else None,
                   route=info.get("extract_route"), seconds=info.get("seconds"), open=len(result["scope"]["open"]),
                   drafts=sum(len(i["drafts"]) for i in items))
            if ok and end.exists():
                review_for_android(result, folder)
            return ok
        await asyncio.sleep(1 if turn < 120 else 8)
    return False


async def main(folder, mode):
    import httpx
    async with httpx.AsyncClient(base_url="http://127.0.0.1:18993", timeout=190, trust_env=False,
                                 headers={"X-Internal-Api-Key": os.environ.pop("LAB_INTERNAL")}) as c:
        if mode == "final":
            return await final(c, folder)
        if mode == "engineering":
            os.environ["LAB_HOST_PASS"] = (folder / "host-pass").read_text()
            return await run(c, folder, live=True, mixed=True, engineering=True)
        return await run(c, folder, mode in ("live", "mixed"), mixed=mode in ("mixed", "mixed-local"))


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    mode = sys.argv[2] if len(sys.argv) > 2 else "local"
    if mode == "voices":
        voices(folder)
        sys.exit(0)
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from assess import report
    logging.disable(logging.CRITICAL)
    try:
        sys.exit(0 if asyncio.run(main(folder, mode)) else 1)
    except Exception as exc:
        import traceback
        def causes(failure):
            if isinstance(failure, BaseExceptionGroup):
                for child in failure.exceptions:
                    yield from causes(child)
            else:
                yield {"type": type(failure).__name__, "frames": [
                    (Path(f.filename).name, f.lineno) for f in traceback.extract_tb(failure.__traceback__)
                    if Path(f.filename).name in {"turns.py", "copilot.py", "token_replay.py", "cloud.py", "call.py"}
                ][-5:]}
        report(stage="reason", causes=list(causes(exc))[:3])
        report(failure=type(exc).__name__, line=[f.lineno for f in traceback.extract_tb(exc.__traceback__)
                                               if f.filename == __file__][-1:],
               status=exc.response.status_code if hasattr(exc, "response") else 0)
        sys.exit(1)
