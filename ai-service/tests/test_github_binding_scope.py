from syntrace_ai.api.ai_service import AskRequest
from syntrace_ai.graph.query_engine import AccessContext


def request_data():
    return {
        "question": "Show repository activity",
        "companyId": "tenant-a",
        "employeeId": "employee-a",
        "allowedProjects": ["TEST"],
        "allowedSynTraceProjectIds": ["project-a"],
    }


def test_missing_bindings_default_to_empty():
    request = AskRequest(**request_data())
    assert request.allowed_github_binding_ids == []


def test_explicit_empty_bindings():
    request = AskRequest(
        **request_data(),
        allowedGitHubBindingIds=[],
    )
    assert request.allowed_github_binding_ids == []


def test_backend_binding_ids_are_accepted():
    request = AskRequest(
        **request_data(),
        allowedGitHubBindingIds=["binding-a", "binding-b"],
    )
    assert request.allowed_github_binding_ids == [
        "binding-a", "binding-b"
    ]


def test_serialization_uses_backend_contract():
    request = AskRequest(
        **request_data(),
        allowedGitHubBindingIds=["binding-a"],
    )
    data = request.model_dump(by_alias=True)
    assert data["allowedGitHubBindingIds"] == ["binding-a"]


def test_access_context_default_is_empty():
    ctx = AccessContext("tenant-a", ("TEST",))
    assert ctx.allowed_github_binding_ids == ()


def test_existing_positional_arguments_are_preserved():
    ctx = AccessContext(
        "tenant-a", ("TEST",), "jira-user",
        ("project-a",), False
    )
    assert ctx.can_read_meetings is False
    assert ctx.allowed_github_binding_ids == ()


def test_access_context_keeps_binding_scope():
    ctx = AccessContext(
        "tenant-a",
        ("TEST",),
        syntrace_projects=("project-a",),
        allowed_github_binding_ids=("binding-a",),
    )
    assert ctx.allowed_github_binding_ids == ("binding-a",)


def test_citation_validation_fails_closed(monkeypatch):
    from syntrace_ai.assistant import answer_generator as ag
    from syntrace_ai.github import github_graph as gg

    def unavailable(*args, **kwargs):
        raise RuntimeError("Database unavailable")

    monkeypatch.setattr(gg, "unverified_claims", unavailable)

    ctx = AccessContext(
        "tenant-a",
        ("TEST",),
        syntrace_projects=("project-a",),
        allowed_github_binding_ids=("binding-a",),
    )

    result = ag._github_checked(
        {
            "status": "ok",
            "answer": "PR #7 was merged.",
            "links": [],
        },
        "Show PR #7",
        ctx,
    )

    assert result["status"] == "search_unavailable"
    assert result["links"] == []
    assert "PR #7 was merged" not in result["answer"]


def test_citations_without_bindings_are_rejected():
    from syntrace_ai.assistant import answer_generator as ag

    ctx = AccessContext("tenant-a", ("TEST",))

    url = "https://github.com/company/private-repo/pull/7"

    result = ag._github_checked(
        {
            "status": "ok",
            "answer": "Here is the requested information.",
            "links": [{"key": "PR-7", "url": url}],
        },
        "Show the details",
        ctx,
    )

    assert result["status"] == "no_results"
    assert result["links"] == []


def test_unauthorized_inline_code_url_is_rejected():
    from syntrace_ai.assistant import answer_generator as ag

    ctx = AccessContext("tenant-a", ("TEST",))

    url = "https://github.com/company/private-repo/blob/main/app.py#L1-L20"

    result = ag._github_checked(
        {
            "status": "ok",
            "answer": f"Read the implementation at {url}",
            "links": [],
        },
        "Where is the implementation?",
        ctx,
    )

    assert result["status"] == "no_results"
    assert url not in result["answer"]
    assert result["links"] == []


def test_agent_denies_missing_binding_scope(monkeypatch):
    from syntrace_ai.assistant.graph_agent import Walk
    from syntrace_ai.github import github_graph as gg

    ctx = AccessContext(
        "tenant-a",
        ("TEST",),
        syntrace_projects=("project-a",),
    )

    def forbidden(*args, **kwargs):
        raise AssertionError("Unauthorized GitHub retrieval")

    for name in (
        "activity",
        "code_progress",
        "indexing_status",
        "jira_vs_github",
        "search_code",
    ):
        monkeypatch.setattr(gg, name, forbidden)

    walk = Walk(ctx)

    for method in (
        walk.github_activity,
        walk.code_progress,
        walk.github_status,
        walk.jira_vs_github,
        walk.search_code,
    ):
        result = method({"key": "TEST-1"})
        assert "No GitHub repository" in result

    assert walk.github is False


def test_history_does_not_reuse_previous_answer():
    from syntrace_ai.assistant import conversation

    ctx = AccessContext(
        "tenant-a",
        ("TEST",),
        syntrace_projects=("project-a",),
    )

    turns = conversation.from_history([
        (
            "What happened to TEST-1?",
            "TEST-1 was completed. PRIVATE_SOURCE_CONTENT. "
            "SECRET-90 belongs to another project.",
        )
    ])

    safe = conversation.authorized_references(turns, ctx)

    assert safe[0][3] == ["TEST-1"]
    assert "PRIVATE_SOURCE_CONTENT" not in str(safe)
    assert "SECRET-90" not in str(safe)


def test_quoted_excerpt_is_not_authorization():
    from syntrace_ai.assistant import conversation

    ctx = AccessContext("tenant-a", ("TEST",))

    turns = conversation.quoted([
        "PRIVATE_SOURCE_CONTENT TEST-1 SECRET-90"
    ])

    safe = conversation.authorized_references(turns, ctx)

    assert safe[0][3] == ["TEST-1"]
    assert "PRIVATE_SOURCE_CONTENT" not in str(safe)
    assert "SECRET-90" not in str(safe)


def test_followup_keeps_allowed_ticket_reference():
    from syntrace_ai.assistant import conversation

    ctx = AccessContext("tenant-a", ("TEST",))

    turns = conversation.from_history([
        ("Find the ticket", "The relevant ticket is TEST-1.")
    ])

    safe = conversation.authorized_references(turns, ctx)

    question = conversation.standalone(
        "What is its status?", safe
    )

    assert "TEST-1" in question


def test_github_user_id_contract():
    for alias in ("gitHubUserId", "githubUserId"):
        request = AskRequest(
            **request_data(),
            **{alias: 12345},
        )
        assert str(request.github_user_id) == "12345"


def test_answer_cache_scope_isolation(monkeypatch):
    from dataclasses import replace
    from syntrace_ai.api import ai_service as api

    monkeypatch.setattr(api, "CACHE_SECONDS", 60)
    monkeypatch.setattr(api, "_answers", {})
    monkeypatch.setattr(
        api.cache_version, "token",
        lambda *args: "test-version"
    )
    monkeypatch.setattr(api.cancel, "check", lambda: None)

    calls = []

    def generate(question, ctx):
        calls.append(ctx)
        return {
            "status": "ok",
            "answer": f"Result {len(calls)}",
            "links": [],
        }

    monkeypatch.setattr(
        api, "generate_answer_result", generate
    )

    ctx = AccessContext(
        "tenant-a",
        ("TEST",),
        employee_id="employee-a",
        jira_account_id="jira-a",
        github_user_id="github-a",
    )

    first = api._cached_answer("Show details", ctx)
    second = api._cached_answer("Show details", ctx)

    assert first == second
    assert len(calls) == 1

    for changed in (
        replace(ctx, tenant_id="tenant-b"),
        replace(ctx, employee_id="employee-b"),
        replace(ctx, jira_account_id="jira-b"),
        replace(ctx, github_user_id="github-b"),
        replace(ctx, allowed_projects=("OTHER",)),
        replace(ctx, syntrace_projects=("p2",)),
        replace(ctx, can_read_meetings=False),
        replace(
            ctx,
            permission_fingerprint=(
                ("can_approve_meeting", True),
            ),
        ),
    ):
        result = api._cached_answer(
            "Show details", changed
        )
        assert result != first

    github_ctx = replace(
        ctx, allowed_github_binding_ids=("b1",)
    )

    one = api._cached_answer("Show details", github_ctx)
    two = api._cached_answer("Show details", github_ctx)

    # Repository-dependent answers are not reused.
    assert one != two


def test_cached_answer_cannot_be_mutated(monkeypatch):
    from syntrace_ai.api import ai_service as api

    monkeypatch.setattr(api, "CACHE_SECONDS", 60)
    monkeypatch.setattr(api, "_answers", {})
    monkeypatch.setattr(
        api.cache_version, "token", lambda *args: "v1"
    )
    monkeypatch.setattr(api.cancel, "check", lambda: None)
    monkeypatch.setattr(
        api, "generate_answer_result",
        lambda *args: {
            "status": "ok",
            "answer": "Original",
            "links": [],
        }
    )

    ctx = AccessContext("tenant-a", ("TEST",))

    result = api._cached_answer("Question", ctx)
    result["answer"] = "Modified"
    result["links"].append({"key": "x", "url": "x"})

    cached = api._cached_answer("Question", ctx)

    assert cached["answer"] == "Original"
    assert cached["links"] == []


def test_correlation_header_has_real_default():
    import inspect
    from syntrace_ai.api.ai_service import ask

    params = inspect.signature(ask).parameters

    assert params["x_correlation_id"].default is None
    assert params["x_internal_api_key"].default is None
