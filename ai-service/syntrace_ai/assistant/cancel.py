"""
cancel.py
Stop a question that the user has added to before its answer came back.

The backend calls DELETE /ask/{correlationId} for the first request, then asks again with both
messages. The first request is still running in this process: every model call checks first
whether its request was cancelled, and stops it with Cancelled. Cancelled is a BaseException on
purpose, so the "a failure falls back to the normal path" handlers do not swallow it.

A cancel can arrive before its request starts, so cancelled ids are kept for a while.
"""
import contextvars
import threading
import time

KEEP_SECONDS = 600
MAX_IDS = 5000

_lock = threading.RLock()
_providers = {}
_cancelled = {}   # correlation id -> when it was cancelled
_latest = {}  # conversation scope -> (correlation, started_at)
_scope = contextvars.ContextVar("syntrace_conversation_scope", default=None)
_current = contextvars.ContextVar("syntrace_request", default=None)


class Cancelled(BaseException):
    """The request was cancelled by the backend. Not an Exception, so fallbacks don't catch it."""


class TimeUp(BaseException):
    """The question used its time (ASK_DEADLINE_SECONDS): no more model calls, so the service can
    answer before the backend gives up waiting. Not an Exception, so fallbacks don't catch it."""


def cancel(correlation_id):
    now = time.monotonic()
    with _lock:
        for old in [k for k, t in _cancelled.items() if now - t > KEEP_SECONDS]:
            del _cancelled[old]
        if len(_cancelled) >= MAX_IDS:
            _cancelled.pop(next(iter(_cancelled)))
        _cancelled[correlation_id] = now
        close = _providers.get(correlation_id)
    if close:
        try:
            close()
        except Exception:
            pass


_deadline = contextvars.ContextVar("syntrace_deadline", default=None)


def start(correlation_id, seconds=None, scope=None, register=True):
    """Latest request wins for one tenant/employee/conversation in this process."""
    if scope is not None and register:
        now = time.monotonic()
        with _lock:
            for key, (_, ts) in list(_latest.items()):
                if now - ts > KEEP_SECONDS:
                    del _latest[key]
            if len(_latest) >= MAX_IDS and scope not in _latest:
                _latest.pop(next(iter(_latest)))
            # A request cancelled before arrival must not supersede the current one.
            if correlation_id not in _cancelled:
                _latest[scope] = (correlation_id, now)
    return (_current.set(correlation_id),
            _deadline.set(time.monotonic() + seconds if seconds else None),
            _scope.set(scope), _partial.set(None))


_partial = contextvars.ContextVar("syntrace_partial", default=None)


def offer_partial(result):
    """What the question found before its time ran out, to answer with instead of nothing."""
    _partial.set(result)


def partial():
    return _partial.get()


def left():
    """Seconds left before the deadline, or None without one."""
    deadline = _deadline.get()
    return None if deadline is None else deadline - time.monotonic()


# A question with this much time left (a background question, SYNT-1227) waits out rate limits instead of
# giving up on a model: nobody is waiting on the line, and the answer comes back when it is ready.
PATIENT_SECONDS = 120


def patient():
    remaining = left()
    return remaining is not None and remaining > PATIENT_SECONDS


def finish(token):
    current, deadline, scope, found = token
    _partial.reset(found)
    _scope.reset(scope)
    _deadline.reset(deadline)
    _current.reset(current)


from contextlib import contextmanager


@contextmanager
def provider(stream):
    correlation = _current.get()
    with _lock:
        check()
        _providers[correlation] = stream.close
    try:
        yield
    finally:
        with _lock:
            _providers.pop(correlation, None)


def current(correlation, scope):
    with _lock:
        latest = _latest.get(scope)
        return correlation not in _cancelled and (latest is None or latest[0] == correlation)


def check_cancelled():
    correlation = _current.get()
    scope = _scope.get()
    if correlation is None:
        return
    with _lock:
        if correlation in _cancelled:
            raise Cancelled(correlation)
        latest = _latest.get(scope) if scope is not None else None
        if latest is not None and latest[0] != correlation:
            raise Cancelled(correlation)


def commit_if_current(work):
    """Serialize a short process-memory/cache mutation with local cancellation."""
    from syntrace_ai import lifecycle
    lifecycle.checkpoint()
    with _lock:
        check()
        return work()


def check():
    """Raise Cancelled when the running request was cancelled. Call it before every model call."""
    check_cancelled()
    remaining = left()
    if remaining is not None and remaining <= 0:
        raise TimeUp()
