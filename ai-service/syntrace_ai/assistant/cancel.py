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
import os
import threading
import time

KEEP_SECONDS = 600
MAX_IDS = 5000

_lock = threading.RLock()
_providers = {}
_cancelled = {}   # correlation id -> when it was cancelled
_latest = {}  # conversation scope -> (correlation, started_at)
# Active request references protect correctness-critical entries from idle-history eviction.
_active_ids = {}
_active_scopes = {}


def _retain(counts, key):
    counts[key] = counts.get(key, 0) + 1


def _release(counts, key):
    count = counts[key] - 1
    if count:
        counts[key] = count
    else:
        del counts[key]


def _trim(history, active, timestamp, now):
    """Bound idle history only; active entries live until their last finish().

    Called under _lock. The total may exceed MAX_IDS by the number of
    distinct active keys; never evict a live cancellation/supersession marker.
    """
    idle = [key for key in history if key not in active]
    for key in idle:
        if now - timestamp(history[key]) > KEEP_SECONDS:
            del history[key]
    idle = [key for key in idle if key in history]
    for key in idle[:max(0, len(idle) - MAX_IDS)]:
        del history[key]


def _prune(now):
    _trim(_cancelled, _active_ids, lambda value: value, now)
    _trim(_latest, _active_scopes, lambda value: value[1], now)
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
        _cancelled.pop(correlation_id, None)  # refresh insertion order
        _cancelled[correlation_id] = now
        _prune(now)
        close = _providers.get(correlation_id)
    if close:
        try:
            close()
        except Exception:
            pass


_deadline = contextvars.ContextVar("syntrace_deadline", default=None)


class BudgetExhausted(TimeUp):
    """Stop retries across planner, agent and final generation."""


_budget = contextvars.ContextVar("ask_budget", default=None)
MAX_ATTEMPTS = int(os.getenv("ASK_MAX_PROVIDER_ATTEMPTS", "8"))
MAX_BACKOFF = float(os.getenv("ASK_MAX_BACKOFF_SECONDS", "3"))


class _Budget:
    def __init__(self):
        self.attempts = MAX_ATTEMPTS
        self.limited = False
        self.backoff = MAX_BACKOFF


def mark_limited():
    budget = _budget.get()
    if budget is not None:
        budget.limited = True


def provider_limited():
    budget = _budget.get()
    return budget is not None and (budget.limited or budget.attempts <= 0)


def can_retry_after(seconds):
    """Do not wait for a route that cannot become usable within this budget."""
    budget = _budget.get()
    if budget is None:
        return True
    with _lock:
        return budget.attempts > 0 and seconds <= budget.backoff


def reserve_attempt():
    check()
    budget = _budget.get()
    if budget is not None:
        with _lock:
            if budget.attempts <= 0:
                raise BudgetExhausted("provider attempts")
            budget.attempts -= 1


def retry_pause(seconds, sleep):
    budget = _budget.get()
    if budget is None:
        return sleep(seconds)
    check()
    remaining = left()
    if remaining is not None and seconds >= remaining:
        raise TimeUp()
    with _lock:
        if budget.attempts <= 0 or seconds > budget.backoff:
            raise BudgetExhausted("retry wait")
        budget.backoff -= seconds
    while seconds > 0:
        chunk = min(seconds, 0.25)
        sleep(chunk)
        seconds -= chunk
        check()


def start(correlation_id, seconds=None, scope=None, register=True):
    """Latest request wins for one tenant/employee/conversation in this process."""
    now = time.monotonic()
    with _lock:
        _prune(now)
        _retain(_active_ids, correlation_id)
        if scope is not None:
            _retain(_active_scopes, scope)
            # A pre-cancelled request must not supersede the current one.
            if register and correlation_id not in _cancelled:
                _latest.pop(scope, None)
                _latest[scope] = (correlation_id, now)
        _prune(now)
    return (_current.set(correlation_id),
            _deadline.set(time.monotonic() + seconds if seconds else None),
            _scope.set(scope), _partial.set(None), _budget.set(_Budget()))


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
    correlation_id, active_scope = _current.get(), _scope.get()
    current, deadline, scope, found, budget = token
    _budget.reset(budget)
    _partial.reset(found)
    _scope.reset(scope)
    _deadline.reset(deadline)
    _current.reset(current)
    with _lock:
        _release(_active_ids, correlation_id)
        if active_scope is not None:
            _release(_active_scopes, active_scope)
        _prune(time.monotonic())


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
