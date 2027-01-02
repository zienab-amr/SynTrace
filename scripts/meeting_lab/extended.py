"""Live sound, Android and analysis on one room. No approval, publication or Jira credentials."""
import asyncio
from dataclasses import replace
import json
import logging
import math
import os
from pathlib import Path
import re
import sys
import time
import traceback

import httpx

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from call import RTC, Capture, ObservedBackend, play, publish, rtc, report
from copilot import seed
from extended_voice import SPEECH
from turns import Turns
import technical
from assess import supported


def now():
    return time.time_ns()//1000000


def metrics(values):
    if not values:
        return dict(n=0)
    values = sorted(values)
    return dict(n=len(values), mean=round(sum(values)/len(values)), median=values[len(values)//2],
                p95=values[math.ceil(.95*len(values))-1], worst=values[-1])


def timing(folder):
    data = []
    for line in (folder/'timing').read_text().splitlines():
        if len(line.split()) == 4:
            room, stamp, through, count = line.split()
            data.append((room, int(stamp), int(through), int(count)))
    return data


async def run(c, folder):
    key = os.environ.pop('ELEVENLABS_API_KEY', '').strip()
    if not key:
        raise RuntimeError('Key absent')
    media = [(folder/f'long-{i}.pcm').read_bytes() for i in range(len(SPEECH))]
    assert len(media) == 42 and all(15*32000 < len(m) < 18*32000 for m in media)
    assert sum(map(len,media)) < 720*32000
    seed((await c.get('/fixture/context')).raise_for_status().json(), technical.APPROVED, technical.OPEN)
    receipt = {}

    class Backend(ObservedBackend):
        async def request(self, method, path, **kwargs):
            result = await super().request(method, path, **kwargs)
            if path.endswith('/transcript'):
                for row in result['items']:
                    if row['status'] == 'accepted':
                        receipt[row['sequenceNumber']] = now()
            return result

    api = Backend(c)
    mid, stamp, _, _ = timing(folder)[0]
    assert now()-timing(folder)[-1][1] < 20000
    active = await api.active()
    assert list(active) == [mid]
    people = [(await c.post(f'/fixture/join/{i}/{mid}')).raise_for_status().json() for i in (1, 2, 4, 3)]
    room = replace(await api.connect(mid, active[mid]), server=RTC)
    ids = {p['participantIdentity'] for p in people[:3]}
    grants = set((await api.policy(room)).grants)
    assert [p['transcriptionConsent'] for p in people] == [True,True,True,False]
    assert ids <= grants and not people[3]['participantIdentity'] in grants
    route = Turns(key,[{'participantIdentity':g} for g in grants],extended=True)
    worker = Capture(api,room,rtc,route)
    clients = [rtc.Room() for p in people]
    tasks = []
    stamps, cards, intervals, failed = {}, {}, {}, []
    done = asyncio.Event()
    seen = 0
    status = None

    async def assist():
        nonlocal seen, status
        while not done.is_set() or seen < len(receipt):
            if not receipt or seen >= max(receipt):
                await asyncio.sleep(.2)
                continue
            try:
                state = (await c.post('/fixture/assist/'+mid)).raise_for_status().json()
                cursor = state['analyzedSequence']
                if cursor > seen:
                    ts = now()
                    for seq in range(seen+1,cursor+1):
                        stamps[seq] = ts
                    for card in state['suggestions']:
                        cards.setdefault(card['id'], (card, ts))
                    seen = cursor
                    report(stage='analysis', through=cursor, received=len(receipt), cards=len(cards))
                if state.get('error'):
                    failed.append('analysis')
                status = state
            except (httpx.HTTPError, ValueError) as exc:
                failed.append(type(exc).__name__)
                report(stage='processor-exception', kind=failed[-1])
                await asyncio.sleep(2)
            await asyncio.sleep(.4)

    async def speak(i):
        mic = i%3
        identity = people[mic]['participantIdentity']
        if job.done() or worker.incomplete or not route.mics[identity].connected.is_set():
            raise RuntimeError('Capture stopped')
        async with route.turn(identity):
            await play(*tracks[mic][:2], bytes(25600))
            start = now()
            await play(*tracks[mic][:2], media[i])
            intervals[i] = (start, now())
            await play(*tracks[mic][:2], bytes(51200))
        report(stage='turn', number=i+1, mic=mic, through=seen, segments=len(receipt))

    try:
        for client, person in zip(clients,people):
            await client.connect(RTC,person['participantToken'],options=rtc.RoomOptions(auto_subscribe=False))
        job = asyncio.create_task(worker.run())
        tasks.append(job)
        tracks = [await publish(client,b'') for client in clients]
        async with asyncio.timeout(25):
            while not all(route.mics[k].connected.is_set() for k in ids):
                if job.done():
                    raise RuntimeError('worker closed')
                await asyncio.sleep(.15)
        denied = worker.media.remote_participants[people[3]['participantIdentity']]
        assert denied.track_publications and not any(p.subscribed or p.track for p in denied.track_publications.values())
        report(stage='ready', android=True, tracks=len(ids), excluded=True)
        processor = asyncio.create_task(assist())
        tasks.append(processor)
        # Deliberately independent of inference. Every second speaker cuts in
        # before the previous sentence ends. A third track starts after the pair.
        async with asyncio.TaskGroup() as group:
            for i, data in enumerate(media):
                if now()-timing(folder)[-1][1] > 60000:
                    raise TimeoutError('Android stopped')
                group.create_task(speak(i))
                if i+1 < len(media):
                    await asyncio.sleep(len(data)/32000 + (-3.5 if i%2==0 else .65))
        await asyncio.sleep(1)
        done.set()
        try:
            await asyncio.wait_for(processor,240)
        except TimeoutError:
            failed.append('backlog')
            report(stage='analysis-backlog', through=seen, received=len(receipt),
                   pending=max(0, len(receipt)-seen), waitSeconds=240)
        for _ in range(65):
            if timing(folder)[-1][2] >= seen:
                break
            await asyncio.sleep(.25)
        rows = (await c.get('/fixture/segments/'+mid)).raise_for_status().json()
        ui = timing(folder)
        assert all(r[0] == mid for r in ui)
        by_turn = {i:[] for i in intervals}
        overlap = technical.paired_overlaps_ms(intervals, len(media))
        indices = {p['participantId']:idx for idx,p in enumerate(people[:3])}
        for row in rows:
            mic = indices[row['participantId']]
            seq = row['sequenceNumber']
            # Attribute split captions by the largest actual timeline intersection
            # on the same independent mic, never by the expected line number.
            left = row['startOffsetMs'] + round(room.started*1000)
            right = row['endOffsetMs'] + round(room.started*1000)
            n, turn = max((min(stop,right)-max(start,left),i) for i,(start,stop) in intervals.items() if i%3==mic)
            if n > 0:
                by_turn[turn].append(seq)
        text = {r['sequenceNumber']:r['text'] for r in rows}
        (folder/'evidence.json').write_text(json.dumps(text))
        speech, app, backend, card_times = [], [], [], []
        arabic = english = 0
        for i,ns in sorted(by_turn.items()):
            if not ns:
                continue
            n = max(ns)
            end = intervals[i][1]
            words = ' '.join(text[s] for s in ns)
            arabic += bool(re.search('[ء-ي]',words))
            english += bool(re.search('[A-Za-z]',words))
            if receipt.get(n,0) >= end:
                speech.append(receipt[n]-end)
            if stamps.get(n,0) >= end:
                backend.append(stamps[n]-end)
            read = next((s for _,s,k,_ in ui if k>=n),None)
            kinds = [card['kind'] for card,_ in cards.values() if set(card.get('lines') or []) & set(ns)]
            if read and read>=end:
                app.append(read-end)
                if kinds:
                    card_times.append(read-end)
            report(stage='coverage',turn=i+1,seq=ns,kinds=kinds,appMs=read-end if read else None)
        report(stage='call',duration=round((intervals[len(media)-1][1]-intervals[0][0])/1000,1),
               audio=round(sum(len(m)/32000 for m in media)), overlaps=sum(t>0 for t in overlap),
               overlapSeconds=round(sum(overlap)/1000,1),
               transcript=len(rows), turns=sum(map(bool,by_turn.values())),arabic=arabic,english=english,
               analyzed=seen, errors=len(failed), assistKinds=sorted(set(v[0]['kind'] for v in cards.values())),
               cards=len(cards), androidCards=max(t[3] for t in ui))
        report(stage='milliseconds',speech=metrics(speech),server=metrics(backend),
               android=metrics(app),withSuggestion=metrics(card_times))
        for path in ('ask','wrap'):
            t0=now()
            try:
                out=(await c.post('/fixture/'+path+'/'+mid)).raise_for_status().json()
                answer=out.get('answer') or {}
                report(stage=path,ms=now()-t0,count=len(out.get('suggestions') or []),
                       correct=bool(path=='ask' and re.search(technical.ANSWER,answer.get('text',''),re.I)
                            and re.search(technical.ANSWER,answer.get('quote',''),re.I) and answer.get('lines')))
            except httpx.HTTPError as exc:
                report(stage=path,ms=now()-t0,failed=type(exc).__name__)
        (folder/'finish').touch()
        drained = await asyncio.wait_for(job,90)
        incomplete = await api.complete(mid,room.worker,drained is True)
        report(stage='ended',drained=drained,incomplete=incomplete)
        assert not incomplete and drained is True
        (folder/'extended-id').write_text(mid)
    finally:
        worker.stop()
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks,return_exceptions=True)
        await asyncio.gather(*(client.disconnect() for client in clients))


async def review(c,folder):
    mid=(folder/'extended-id').read_text()
    start=next(s for _,s,k,_ in timing(folder) if k==-1)
    rows={int(n):v for n,v in json.loads((folder/'evidence.json').read_text()).items()}
    t=now()
    while now()-t < 32*60*1000:
        state=(await c.post('/fixture/process/'+mid)).raise_for_status().json()
        if state['status']=='Completed':
            break
        if state['error'] or state['captureIncomplete']:
            report(stage='analysis-error', ms=now()-start, status=state['status'])
            raise RuntimeError('Analysis error')
        await asyncio.sleep(2)
    assert state['status']=='Completed'
    result=(await c.get('http://127.0.0.1:18000/meetings/'+state['analysisSourceId'],
        params={'companyId':state['company'],'allowedProjects':state['project']})).raise_for_status().json()
    items=result['items']
    drafts=[d for item in items for d in item['drafts']]
    report(stage='long-review',ms=now()-start,items=len(items),evidence=sum(supported(i,rows) for i in items),
           summary=bool(result['summary']),drafts=len(drafts),analysisError=bool(result.get('analysisError')),
           seconds=(result.get('runInfo') or {}).get('seconds'), status=result['status'],
           agreed=len(result['scope']['agreed']),open=len(result['scope']['open']),excluded=len(result['scope']['outOfScope']))
    for _ in range(100):
        ready=next((s for _,s,k,_ in timing(folder) if k==-2),None)
        if ready:
            report(stage='android-review',ms=ready-start)
            break
        await asyncio.sleep(.5)
    assert ready and result['status']=='pending_review' and items and result['summary'] and not result.get('analysisError')
    assert not any(d.get('jiraKey') for d in drafts)


async def main(folder,phase):
    async with httpx.AsyncClient(base_url='http://127.0.0.1:18993',timeout=185,trust_env=False,
              headers={'X-Internal-Api-Key':(folder/'internal').read_text()}) as c:
        await (run(c,folder) if phase=='speak' else review(c,folder))


if __name__=='__main__':
    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(main(Path(sys.argv[1]),sys.argv[2]))
    except Exception as exc:
        while isinstance(exc,BaseExceptionGroup):
            exc=exc.exceptions[0]
        report(stage='stop',kind=type(exc).__name__,frames=[(Path(f.filename).name,f.lineno)
               for f in traceback.extract_tb(exc.__traceback__)][-8:],code=getattr(getattr(exc,'response',None),'status_code',0))
        sys.exit(1)
