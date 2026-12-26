
from types import SimpleNamespace
from unittest.mock import Mock, patch

import pytest

from syntrace_ai.assistant import graph_agent, cancel, timing


class RateLimitError(Exception):
    pass


@pytest.mark.parametrize(
    "remaining, expected_models, should_wait",
    [
        (30, ["primary", "primary"], True),
        (5, ["primary", "fallback"], False),
        (12.5, ["primary", "fallback"], False),
        (None, ["primary", "primary"], True),
    ],
)
def test_rate_limit_respects_deadline(
    remaining, expected_models, should_wait
):
    agent = graph_agent
    client = Mock()

    message = SimpleNamespace(
        content="Test answer",
        tool_calls=None,
    )

    completion = SimpleNamespace(
        choices=[SimpleNamespace(message=message)]
    )

    client.chat.completions.create.side_effect = [
        RateLimitError("try again in 10s"),
        completion,
    ]

    with (
        patch.object(agent.ag, "routes",
                     return_value=["primary", "fallback"]),
        patch.object(agent.ag, "client_for",
                     side_effect=lambda route: (client, route)),
        patch.object(agent.ag, "note_limit"),
        patch.object(agent.ag, "count_tokens"),
        patch.object(agent.ag, "call_timeout",
                     return_value=3),
        patch.object(cancel, "left",
                     return_value=remaining),
        patch.object(agent.time, "sleep") as sleep,
        patch.object(timing, "error_label",
                     return_value="RateLimitError"),
        patch.object(agent, "RATE_WAIT_MAX", 20),
    ):
        result = agent._ask(
            [{"role": "user", "content": "Test question"}],
            last_step=False,
        )

    actual_models = [
        call.kwargs["model"]
        for call in client.chat.completions.create.call_args_list
    ]

    assert result is message
    assert actual_models == expected_models

    if should_wait:
        sleep.assert_called_once_with(10.5)
    else:
        sleep.assert_not_called()

def test_timeout_reserves_budget_and_moves_to_fallback():
    primary, fallback = Mock(), Mock()
    timeout = type("APITimeoutError", (Exception,), {})()
    primary.chat.completions.create.side_effect = timeout
    message = SimpleNamespace(content="Checked", tool_calls=None)
    fallback.chat.completions.create.return_value = SimpleNamespace(choices=[SimpleNamespace(message=message)])
    with (
        patch.object(graph_agent.ag, "routes", return_value=["a", "b"]),
        patch.object(graph_agent.ag, "client_for", side_effect=[(primary, "a"), (fallback, "b")]),
        patch.object(graph_agent.ag, "count_tokens"),
        patch.object(graph_agent.ag, "GROQ_TIMEOUT", 30),
        patch.object(cancel, "left", return_value=10),
    ):
        assert graph_agent._ask([], False) is message
    assert primary.chat.completions.create.call_args.kwargs["timeout"] == 5
    assert fallback.chat.completions.create.call_args.kwargs["timeout"] == 10


def test_groq_timing_counts_requests_and_does_not_record_text(caplog):
    caplog.set_level("INFO", logger="syntrace.timing")
    with pytest.raises(ValueError), timing.groq_call("agent", "sample-model"):
        timing.groq_request(None)
        timing.groq_request(None)
        raise ValueError("private prompt")
    assert "model=sample-model" in caplog.text
    assert "attempts=2 outcome=ValueError" in caplog.text
    assert "private prompt" not in caplog.text
