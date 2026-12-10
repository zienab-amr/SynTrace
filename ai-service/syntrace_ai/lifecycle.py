"""Read the backend's authoritative organization generation at work boundaries."""
import contextvars
import os
from contextlib import contextmanager
from urllib.parse import quote

import requests


class Unavailable(RuntimeError):
    pass


class Inactive(Unavailable):
    pass


class Missing(Inactive):
    pass


_current = contextvars.ContextVar("organization_lifecycle", default=None)


def revision(company):
    base = os.getenv("KNOWLEDGE_API_URL", "").rstrip("/")
    key = os.getenv("AI_API_KEY")
    if not base or not key or not company or company in (".", ".."):
        raise Unavailable("organization lifecycle unavailable")
    try:
        response = requests.get(f"{base}/api/internal/organizations/{quote(company, safe='')}/lifecycle",
                                headers={"X-Internal-Api-Key": key}, timeout=(2, 4), allow_redirects=False)
        if response.status_code == 404:
            raise Missing("organization missing")
        if response.status_code == 403:
            raise Inactive("organization unavailable")
        if response.status_code != 200:
            raise Unavailable("organization lifecycle unavailable")
        data = response.json()
    except (requests.RequestException, ValueError) as exc:
        raise Unavailable("organization lifecycle unavailable") from exc
    if not isinstance(data, dict) or data.get("companyId") != company:
        raise Unavailable("invalid organization lifecycle")
    if data.get("status") != "active":
        raise Inactive("organization unavailable")
    value = data.get("revision")
    if not isinstance(value, str) or not value.strip():
        raise Unavailable("missing lifecycle revision")
    return value


def check(company, expected):
    if revision(company) != expected:
        raise Inactive("organization lifecycle changed")


def checkpoint():
    state = _current.get()
    if state:
        check(*state)


def execute_write(session, work, *args, **kwargs):
    def guarded(tx):
        checkpoint()
        result = work(tx, *args, **kwargs)
        checkpoint()
        return result
    return session.execute_write(guarded)


def current_revision():
    state = _current.get()
    return state[1] if state else None


@contextmanager
def operation(company, expected=None):
    value = revision(company)
    if expected is not None and expected != value:
        raise Inactive("organization lifecycle changed")
    token = _current.set((company, value))
    try:
        yield value
        check(company, value)
    finally:
        _current.reset(token)
