"""Validate mobile API responses against a disposable publication ledger."""
import asyncio
import json
import os
import sys
import uuid
from pathlib import Path

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parent))
import realtime


async def run():
    credentials = json.loads(Path(sys.argv[1]).read_text())
    for key in ("LAB_HOST_PASS", "LAB_MEMBER_PASS"):
        os.environ[key] = credentials[key]
    async with httpx.AsyncClient(base_url=realtime.BASE, trust_env=False, timeout=40) as client:
        host, _ = await realtime.login(client, "host")
        member, _ = await realtime.login(client, "member")
        grants = (await client.get("/api/permissions/me", headers=host)).raise_for_status().json()
        assert "Meetings.PublishJiraTasks" in grants["permissions"]
        root = "/api/meetings/fixture-review"
        item, = (await client.get(root, headers=host)).raise_for_status().json()["items"]
        draft = root + "/drafts/" + item["drafts"][0]["id"]

        async def post(path, data, expected=200, headers=host):
            response = await client.post(path, json=data, headers=headers)
            print("LAB mobile", path.rsplit("/", 1)[-1], response.status_code, flush=True)
            assert response.status_code == expected
            return response.json() if expected == 200 else None

        review = {"approve": [item["id"]], "delete": [], "links": {}}
        await post(root+"/review", review, 403, member)
        assert (await post(root+"/review", review))["status"] == "approved"
        await post(draft+"/review", {"expectedRevision": 1, "action": "approve"})
        request = {"expectedRevision": 2, "requestId": str(uuid.uuid4()), "assigneeChoices": []}
        await post(draft+"/publish/prepare", request, 403, member)
        await post(draft+"/publish/prepare", dict(request, expectedRevision=1), 409)
        prep = await post(draft+"/publish/prepare", request)
        assert prep["readyForStaging"] and prep["publicationEnabled"] and prep["projectKey"] == "LAB"
        request.update(parentIssueTypeId=prep["parentIssueTypeId"], payloadFingerprint=prep["payloadFingerprint"])
        plan = await post(draft+"/publish/stage", request)
        assert plan["state"] == "staged" and not plan["published"]
        body = {k: request[k] for k in ("requestId", "payloadFingerprint", "expectedRevision")}
        dispatch = draft+"/publication/steps/0/execute"
        await post(dispatch, body, 403, member)
        await post(dispatch, dict(body, requestId=str(uuid.uuid4())), 409)
        for _ in range(2):
            sent = await post(dispatch, body)
            assert sent["state"] == "completionPending" and sent["jiraKey"] == "LAB-101"
        done = await post(draft+"/publication/complete", body)
        assert done["aiCompletionSynced"] and done["state"] == "completed"
        saved = (await client.get(draft+"/publication", headers=host)).raise_for_status().json()
        assert saved == done and saved["publicationId"] == plan["publicationId"]
        print("LAB mobile denied outsider, rejected stale plan, replay safe, verified completion")


if __name__ == "__main__":
    asyncio.run(run())
