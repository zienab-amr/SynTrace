"""Per-request delivery of final text. Planning and tool arguments stay private."""
import contextvars
import re

from syntrace_ai.assistant import cancel, timing

sink = contextvars.ContextVar("assistant_stream", default=None)


class ProviderUnavailable(RuntimeError):
    """No stream output was released and no route remains."""


def generate(messages, validate):
    """Only the terminal provider call streams. Validate complete lines before releasing them."""
    from syntrace_ai.assistant import answer_generator as ag
    send = sink.get()
    routes = list(ag.routes())
    while routes:
        route = ag.pick_ready_route(routes)
        if route is None:
            break
        routes.remove(route)
        emitted = ""
        pending = ""
        try:
            cancel.check()
            client, model = ag.client_for(route)
            with timing.groq_call("stream", model), client.chat.completions.create(model=model, messages=messages, stream=True,
                                                temperature=0, timeout=ag.call_timeout(bool(routes))) as stream, cancel.provider(stream):
                for chunk in stream:
                    cancel.check()
                    if not chunk.choices:
                        continue
                    pending += chunk.choices[0].delta.content or ""
                    if len(emitted) + len(pending) > 100_000:
                        raise ValueError("stream too long")
                    while (match := re.search(r"\n|(?<=[.!?؟])\s+", pending)):
                        part, pending = pending[:match.end()], pending[match.end():]
                        validate(emitted + part)
                        send(part)
                        emitted += part
                if pending:
                    validate(emitted + pending)
                    send(pending)
                if emitted or pending:
                    return emitted + pending
        except Exception as exc:
            if emitted:
                raise
            if type(exc).__name__ == "RateLimitError":
                ag.note_limit(exc, route)
            elif type(exc).__name__ not in ("APITimeoutError", "APIConnectionError") or not routes:
                raise
    raise ProviderUnavailable("stream provider unavailable")
