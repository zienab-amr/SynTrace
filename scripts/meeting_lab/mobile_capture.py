"""Inject a synthetic final segment only into the consented Android room.
Use the real worker, analysis and finalization HTTP contracts. No microphone,
Jira credentials, user data, cloud STT or external model is required here.
"""
import base64
from datetime import datetime
import json
import os
import sys
import time

import httpx


def selected():
    return json.loads(base64.b64decode(os.environ["LAB_REVIEW"], validate=True))


def run(client):
    deadline = time.monotonic() + 1200
    while time.monotonic() < deadline:
        rooms = client.get("/api/internal/meetings/active").raise_for_status().json()["items"]
        if rooms:
            room, = rooms
            break
        time.sleep(1)
    else:
        raise TimeoutError("No room")
    mid = room["meetingId"]
    root = "/api/internal/meetings/" + mid
    for _ in range(120):
        policy = client.get(root + "/capture/policy").raise_for_status().json()
        if policy["speakers"]:
            break
        time.sleep(.25)
    speaker, = policy["speakers"]
    connection = client.post(root + "/capture/connect").raise_for_status().json()
    assert connection["meetingId"] == mid
    worker = connection["workerParticipantId"]
    consent = speaker["consentAtUtc"]
    offset = max(0, int((datetime.fromisoformat(consent) -
                         datetime.fromisoformat(room["startedAtUtc"])).total_seconds()*1000)+2)
    time.sleep(1)
    fixture = selected()
    segment = dict(participantIdentity=speaker["participantIdentity"], sourceSegmentId="synthetic-1",
                   startOffsetMs=offset, endOffsetMs=offset+800, text=fixture["evidence"], consentAtUtc=consent)
    receipt, = client.post(root + "/transcript", json=dict(workerParticipantId=worker, segments=[segment])
                           ).raise_for_status().json()["items"]
    assert receipt["status"] == "accepted" and receipt["sequenceNumber"] == 1
    print("LAB consented replay accepted", flush=True)
    for _ in range(25):
        state = client.post("/fixture/assist/" + mid).raise_for_status().json()
        if state["analyzedSequence"] == 1:
            break
        time.sleep(.5)
    card, = state["suggestions"]
    assert state["meetingId"] == mid and card["lines"] == [1] and card["kind"] == "missing"
    assert card["quote"] == fixture["evidence"] and card["text"] == fixture["question"]
    print("LAB real private question matched", flush=True)
    for _ in range(220):
        if not client.get("/api/internal/meetings/active").raise_for_status().json()["items"]:
            break
        time.sleep(.5)
    for _ in range(20):
        reply = client.post(root + "/capture/complete", json=dict(workerParticipantId=worker, fullyFlushed=True))
        if reply.status_code != 409:
            break
        time.sleep(.5)
    seal = reply.raise_for_status().json()
    assert seal["meetingId"] == mid and seal["transcriptSequence"] == 1 and not seal["captureIncomplete"]
    print("LAB real capture sealed", flush=True)
    for _ in range(60):
        status = client.post("/fixture/process/" + mid).raise_for_status().json()
        assert not status["error"] and not status["captureIncomplete"]
        if status["status"] == "Completed":
            break
        time.sleep(1)
    assert status["status"] == "Completed"
    source = status["analysisSourceId"]
    assert source.startswith("live-room-")
    data = client.get("http://127.0.0.1:18000/meetings/" + source, params={
        "companyId": status["company"], "allowedProjects": status["project"]}).raise_for_status().json()
    item, = data["items"]
    assert data["status"] == "pending_review" and data["summary"] and not data.get("analysisError")
    assert item["evidence"] == card["quote"] and item["clarifyingQuestion"] == card["text"]
    assert item["evidenceLines"] == [1] and item["evidenceSegments"][0]["sequenceNumber"] == 1
    assert item["needsReview"] and not item["drafts"]
    print("LAB same room sealed review verified", flush=True)


if __name__ == "__main__":
    try:
        with httpx.Client(base_url="http://127.0.0.1:18993", timeout=50, trust_env=False,
                          headers={"X-Internal-Api-Key": os.environ.pop("LAB_INTERNAL")}) as c:
            run(c)
    except Exception as exc:
        import traceback
        print("LAB replay failure", type(exc).__name__, [f.lineno for f in traceback.extract_tb(exc.__traceback__)
              if f.filename.endswith("mobile_capture.py")], getattr(getattr(exc, "response", None), "status_code", 0))
        sys.exit(1)
