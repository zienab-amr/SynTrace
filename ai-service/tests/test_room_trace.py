from test_traceability_lookup import page, evaluation, REV, plan, body
from syntrace_ai.meetings.live_evidence import LiveEvidenceScope, trace


def scope(body, **changes):
    params = dict(companyId="co", employeeId="emp", projectId="p", scopeId=REV,
                  requirements=True, authorizationRevision=REV, traceabilityGrant="opaque",
                  tracePermissions=body["featureAuthorization"]["effectivePermissions"])
    return LiveEvidenceScope(**{**params, **changes})


def test_room_uses_one_project_and_pinned_read(body, plan):
    calls, replies = plan
    item = evaluation()
    item["delivery"]["state"] = "blocked"
    replies.extend([(REV, page()), (REV, item)])
    access = scope(body)
    row, = trace(access, "Client: متطلب: Reset password\nIs this delivered?")
    assert row["type"] == "traceability" and "Delivery is blocked" in row["text"]
    assert calls[0]["search"] == "Reset password"
    assert calls[1]["expectedReadRevision"] == REV
    assert all(c["projectId"] == "p" and c["employeeId"] == "emp" for c in calls)
    assert "opaque" not in str(row) + repr(access) + access.model_dump_json()


def test_no_trace_for_ambiguous_or_denied_context(body, plan):
    calls, replies = plan
    for override in (dict(tracePermissions=[]), dict(requirements=False), dict(traceabilityGrant=None)):
        assert not trace(scope(body, **override), "Requirement: Login")
    assert not trace(scope(body), "Requirement: Login\nRequirement: Payment")
    assert not calls
    replies.append((REV, page(total=2)))
    assert not trace(scope(body), "Requirement: Login")
    assert len(calls) == 1
