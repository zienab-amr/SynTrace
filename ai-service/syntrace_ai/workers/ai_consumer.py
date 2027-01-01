"""
ai_consumer.py
RabbitMQ consumer of the AI side. Reads syntrace.ai.jira and keeps Neo4j in step with Jira.

  python ai_consumer.py

The backend owns the topology. For local development set AI_DECLARE_TOPOLOGY=1 to declare it here.
Messages are handled one at a time and are acked only after their work is done or they were parked.
Embeddings run in their own thread, so a long run never delays Jira events. That thread finds its
work from the graph, so it resumes by itself after a restart or an Ollama failure.
"""
import json
from syntrace_ai import lifecycle
from syntrace_ai.assistant import cache_version
import logging
import os
import re
import signal
import threading
import time
from concurrent.futures import ThreadPoolExecutor, wait
from dataclasses import dataclass, field, replace
from datetime import datetime, timedelta, timezone

import pika
from dotenv import load_dotenv

load_dotenv()

from syntrace_ai.workers import event_reliability as rel
from syntrace_ai.graph import field_catalog
from syntrace_ai.graph import ingest
from syntrace_ai.workers import webhook_handler

log = logging.getLogger("syntrace.consumer")

RETRY_HEADER = "x-retry-count"
RETRY_ROUTING_KEY = "retry"
DEAD_ROUTING_KEY = "dead"


@dataclass
class Settings:
    host: str = field(default_factory=lambda: os.getenv("RABBITMQ_HOST", "localhost"))
    port: int = field(default_factory=lambda: int(os.getenv("RABBITMQ_PORT", "5672")))
    vhost: str = field(default_factory=lambda: os.getenv("RABBITMQ_VHOST", "/"))
    user: str = field(default_factory=lambda: os.getenv("RABBITMQ_USER", "guest"))
    password: str = field(default_factory=lambda: os.getenv("RABBITMQ_PASSWORD", "guest"))
    exchange: str = field(default_factory=lambda: os.getenv("AI_EVENTS_EXCHANGE", "syntrace.events"))
    queue: str = field(default_factory=lambda: os.getenv("AI_QUEUE", "syntrace.ai.jira"))
    retry_exchange: str = field(default_factory=lambda: os.getenv("AI_RETRY_EXCHANGE", "syntrace.ai.retry"))
    retry_queue: str = field(default_factory=lambda: os.getenv("AI_RETRY_QUEUE", "syntrace.ai.jira.retry"))
    dead_exchange: str = field(default_factory=lambda: os.getenv("AI_DEAD_EXCHANGE", "syntrace.ai.dlx"))
    dead_queue: str = field(default_factory=lambda: os.getenv("AI_DEAD_QUEUE", "syntrace.ai.jira.dead-letter"))
    bindings: tuple = ("jira.#", "ai.#")
    retry_ttl_ms: int = field(default_factory=lambda: int(os.getenv("AI_RETRY_TTL_MS", "30000")))
    max_retries: int = field(default_factory=lambda: int(os.getenv("AI_MAX_RETRIES", "5")))


def jira_settings(split=None):
    if split is None:
        split = os.getenv("SYNTRACE_JIRA_AI_SPLIT_QUEUES", "false").lower() in ("1", "true", "yes")
    base = Settings()
    if not split:
        return [base]
    configs = []
    for name, bindings in (("realtime", ("jira.#", "ai.company.#")), ("backfill", ("ai.import.#",))):
        queue = f"syntrace.ai.jira.{name}"
        prefix = f"AI_{name.upper()}"
        configs.append(replace(base, queue=queue, bindings=bindings,
            retry_exchange=f"{queue}.retry.exchange", dead_exchange=f"{queue}.dlx",
            retry_queue=os.getenv(f"{prefix}_RETRY_QUEUE", f"{queue}.retry"),
            dead_queue=os.getenv(f"{prefix}_DEAD_QUEUE", f"{queue}.dead-letter")))
    return configs


class ImportCatalogPending(RuntimeError):
    retryable = True


@dataclass
class Decision:
    action: str          # ack | retry | dead
    reason: str = ""


class CatalogStore:
    """Custom-field definitions per company and Jira site, kept in Neo4j."""

    def __init__(self, session_factory, read_through=False):
        self.session_factory, self._cache = session_factory, {}
        self.read_through = read_through

    @staticmethod
    def _uid(tenant, site):
        return f"{tenant}:site:{site}:field-catalog"

    def save(self, tenant, site, fields):
        meta = field_catalog.meta_from_api(fields)
        with self.session_factory() as session:
            lifecycle.execute_write(session, lambda tx: tx.run(
                "MERGE (c:FieldCatalog {uid: $uid}) SET c.tenant_id = $t, c.jira_site_id = $s, "
                "c.meta_json = $meta, c.updated_at = $now", uid=self._uid(tenant, site), t=tenant, s=site,
                meta=json.dumps(meta, ensure_ascii=False), now=datetime.now(timezone.utc).isoformat()))
        self._cache[(tenant, site)] = meta
        return len(meta)

    def get(self, tenant, site):
        key = (tenant, site)
        if self.read_through or key not in self._cache:
            with self.session_factory() as session:
                row = session.execute_read(lambda tx: tx.run(
                    "MATCH (c:FieldCatalog {uid: $uid}) RETURN c.meta_json AS meta",
                    uid=self._uid(tenant, site)).single())
            self._cache[key] = json.loads(row["meta"]) if row else {}
        return self._cache[key]

    @staticmethod
    def _run_uid(tenant, site, run_id):
        import hashlib
        return "import:" + hashlib.sha256(json.dumps([tenant, site, run_id]).encode()).hexdigest()

    def save_run(self, tenant, site, run_id, fields):
        meta = field_catalog.meta_from_api(fields)
        uid = self._run_uid(tenant, site, run_id)
        with self.session_factory() as session:
            lifecycle.execute_write(session, lambda tx: tx.run(
                "MERGE (c:ImportFieldCatalog {uid: $uid}) "
                "SET c.tenant_id = $t, c.jira_site_id = $s, c.correlation_id = $run, c.meta_json = $meta",
                uid=uid, t=tenant, s=site, run=run_id, meta=json.dumps(meta, ensure_ascii=False)).consume())
        # Current real-time catalog is maintained separately by the normal catalog path.
        return self.save(tenant, site, fields)

    def get_run(self, tenant, site, run_id):
        with self.session_factory() as session:
            row = session.execute_read(lambda tx: tx.run(
                "MATCH (c:ImportFieldCatalog {uid: $uid, tenant_id: $t}) RETURN c.meta_json AS meta",
                uid=self._run_uid(tenant, site, run_id), t=tenant).single())
        if row is None:
            raise ImportCatalogPending("waiting for this import run's field catalog")
        return json.loads(row["meta"])

    def mark_completed(self, tenant, site, run_id):
        with self.session_factory() as session:
            lifecycle.execute_write(session, lambda tx: tx.run(
                "MERGE (r:ImportRun {uid: $uid}) SET r.tenant_id = $t, r.jira_site_id = $s, "
                "r.correlation_id = $run, r.completion_received = true",
                uid=self._run_uid(tenant, site, run_id), t=tenant, s=site, run=run_id).consume())

    def forget(self, tenant):
        self._cache = {k: v for k, v in self._cache.items() if k[0] != tenant}


def tenants_missing_embeddings():
    from syntrace_ai.meetings.meeting_notes import tenants_missing_chunk_embeddings
    from syntrace_ai.graph.query_engine import run_query
    rows = run_query("MATCH (w:WorkItem) WHERE w.summary IS NOT NULL AND w.embedding_hash IS NULL "
                     "RETURN DISTINCT w.tenant_id AS tenant")
    tenants = [r["tenant"] for r in rows if r["tenant"]]
    from syntrace_ai.github import github_graph
    return list(dict.fromkeys(tenants + tenants_missing_chunk_embeddings()
                              + github_graph.tenants_missing_embeddings(run_query)))


def _bump_after_embed(tenant):
    """New embeddings change what search finds, so saved answers are out of date."""
    cache_version.bump(tenant, lambda: webhook_handler.get_driver().session())


def embed_tenant(tenant):
    """Tickets, then approved meeting chunks the service could not embed when they were approved."""
    from syntrace_ai.workers.build_embeddings import embed_work_items_detailed
    from syntrace_ai.meetings.meeting_notes import embed_source_chunks
    from syntrace_ai.github import github_graph
    from syntrace_ai.graph.embeddings import embed_texts
    from syntrace_ai.graph.query_engine import run_query
    stored, failed = embed_work_items_detailed(tenant)
    chunks_stored, chunks_failed = embed_source_chunks(tenant)
    github_stored = github_graph.embed_pending(tenant, run_query, embed_texts)   # code, pull requests, commits
    return stored + chunks_stored + github_stored, failed + chunks_failed


class EmbeddingWorker:
    """Keeps embeddings complete in the background. A failed run is tried again on the next pass."""

    def __init__(self, embed=embed_tenant, find_pending=tenants_missing_embeddings, interval=None):
        self.embed, self.find_pending = embed, find_pending
        self.interval = interval or int(os.getenv("AI_EMBED_INTERVAL_SECONDS", "300"))
        self._wake, self._stop = threading.Event(), threading.Event()

    def request(self, _tenant=None):
        self._wake.set()

    def stop(self):
        self._stop.set()
        self._wake.set()

    def run_pass(self):
        try:
            tenants = self.find_pending()
        except Exception as exc:
            log.warning("embedding scan failed: %s", type(exc).__name__)
            return
        for tenant in tenants:
            if self._stop.is_set():
                return
            try:
                with lifecycle.operation(tenant):
                    self.embed(tenant)
                    lifecycle.checkpoint()
                    _bump_after_embed(tenant)
            except Exception as exc:
                log.warning("embedding run failed, will try again: %s", type(exc).__name__)

    def _loop(self):
        while not self._stop.is_set():
            self._wake.clear()
            self.run_pass()
            self._wake.wait(self.interval)

    def start(self):
        threading.Thread(target=self._loop, name="embeddings", daemon=True).start()


class EventProcessor:
    """Turns one message into graph writes and says what to do with it. No RabbitMQ code here."""

    def __init__(self, session_factory=None, catalog=None, handle=None, embed=None, historical=False, split=False):
        self.session_factory = session_factory or (lambda: webhook_handler.get_driver().session())
        self.catalog = catalog or CatalogStore(self.session_factory, read_through=split)
        self.historical = historical
        self.handle = handle or webhook_handler.handle_event
        self.embed = embed

    def process(self, body, correlation_id=None):
        """Apply one message, preserving the historical import run ID."""
        if self.historical:
            try:
                event = json.loads(body)
                if not isinstance(event, dict):
                    return Decision("dead", "invalid json")
                declared = event.get("correlationId")
                if declared and correlation_id and declared != correlation_id:
                    return Decision("dead", "conflicting import correlation IDs")
                event["correlationId"] = declared or correlation_id
                if not event["correlationId"]:
                    return Decision("dead", "historical correlation ID is required")
                body = json.dumps(event).encode()
            except (ValueError, TypeError):
                return Decision("dead", "invalid json")
        try:
            envelope = json.loads(body)
        except (ValueError, TypeError):
            return Decision("dead", "invalid json")
        if not isinstance(envelope, dict):
            return Decision("dead", "invalid json")
        tenant = envelope.get("companyId")
        if tenant and envelope.get("eventType") not in COMPANY_EVENTS:
            try:
                with lifecycle.operation(tenant, envelope.get("lifecycleRevision")):
                    decision = self._process(body)
            except lifecycle.Unavailable:
                return Decision("retry", "organization lifecycle unavailable")
        else:
            decision = self._process(body)
        if decision.action == "ack":
            try:
                event = json.loads(body)
                tenant, kind = event.get("companyId"), event.get("eventType")
            except (ValueError, AttributeError):
                tenant = kind = None
            if tenant and kind not in ("FieldCatalog",) + COMPANY_EVENTS:
                cache_version.bump(tenant, self.session_factory)
        return decision

    def _process(self, body):
        try:
            event = json.loads(body)
            if not isinstance(event, dict):
                raise ValueError("not an object")
        except ValueError:
            return Decision("dead", "invalid json")
        tenant, site = event.get("companyId"), event.get("cloudId")
        kind = event.get("eventType")
        if not tenant or not kind:
            return Decision("dead", "companyId and eventType are required")
        if kind == "CompanyDisconnected":
            return self._guard(lambda: self._disconnect(tenant))
        if kind == "CompanyDeleted":
            return self._guard(lambda: self._delete_if_missing(tenant))
        if kind == "CompaniesSnapshot":
            return self._companies_snapshot(event)
        if not site:
            return Decision("dead", "cloudId is required (schemaVersion 2)")
        if kind == "FieldCatalog":
            fields = (event.get("payload") or {}).get("fields")
            if not isinstance(fields, list):
                return Decision("dead", "FieldCatalog needs payload.fields")
            if self.historical:
                return self._guard(lambda: self.catalog.save_run(tenant, site, event["correlationId"], fields))
            return self._guard(lambda: self.catalog.save(tenant, site, fields))
        if kind == "PriorityCatalog":
            names = [p.get("name") for p in (event.get("payload") or {}).get("priorities") or []
                     if isinstance(p, dict) and p.get("name")]
            if not names:
                return Decision("dead", "PriorityCatalog needs payload.priorities with names")
            return self._guard(lambda: self._save_priorities(tenant, site, names))
        if kind == "IssueSnapshot":
            return self._guard(lambda: self._snapshot(event, tenant, site))
        if kind == "ImportCompleted":
            if self.historical:
                result = self._guard(lambda: self.catalog.mark_completed(tenant, site, event["correlationId"]))
                if result.action != "ack":
                    return result
            if self.embed:
                self.embed(tenant)
            return Decision("ack")
        return self._webhook(event, tenant, site)

    def _guard(self, work):
        try:
            rel.run_with_retry(work, max_attempts=3, transient=_is_retryable)
            return Decision("ack")
        except Exception as exc:
            return Decision("retry" if isinstance(exc, lifecycle.Unavailable) or _is_retryable(exc) else "dead", f"{type(exc).__name__}: {exc}")

    def _snapshot(self, event, tenant, site):
        issue = event.get("payload")
        if not isinstance(issue, dict) or not issue.get("key"):
            raise ValueError("IssueSnapshot needs a Jira issue in payload")
        meta = (self.catalog.get_run(tenant, site, event["correlationId"]) if self.historical
                else self.catalog.get(tenant, site))
        with self.session_factory() as session:
            return lifecycle.execute_write(session, lambda tx: ingest.upsert_issue_detailed(
                tx, issue, tenant, payload_mode="full", site_id=site, authoritative=True,
                field_meta=meta, browse_base=event.get("siteUrl")))

    def _webhook(self, event, tenant, site):
        raw = event.get("rawWebhook")
        if not isinstance(raw, dict):
            return Decision("dead", "rawWebhook is required (schemaVersion 2)")
        try:
            meta = self.catalog.get(tenant, site)
        except Exception as exc:
            return Decision("retry" if isinstance(exc, lifecycle.Unavailable) or _is_retryable(exc) else "dead", f"{type(exc).__name__}: {exc}")
        result = self.handle(raw, tenant, site_id=site, delivery_id=event.get("eventId"), max_attempts=3,
                             session_factory=self.session_factory, field_meta=meta,
                             browse_base=event.get("siteUrl"))
        if result.outcome == "failed":
            return Decision("retry", result.error or "transient failure")
        if result.outcome == "rejected":
            return Decision("dead", result.error or result.status)
        return Decision("ack")

    def _save_priorities(self, tenant, site, names):
        """Jira's priorities in its own order, highest first, so "highest priority" needs no fixed names."""
        with self.session_factory() as session:
            lifecycle.execute_write(session, lambda tx: tx.run(
                "MERGE (c:PriorityCatalog {uid: $uid}) SET c.tenant_id = $t, c.jira_site_id = $s, "
                "c.names = $names, c.updated_at = $now", uid=f"{tenant}:site:{site}:priority-catalog",
                t=tenant, s=site, names=names[:100], now=datetime.now(timezone.utc).isoformat()))

    def _delete_if_missing(self, tenant):
        try:
            lifecycle.revision(tenant)
        except lifecycle.Missing:
            self._delete_company(tenant)
        except lifecycle.Inactive:
            return  # A suspended or restricted company keeps its snapshot.

    def _delete_company(self, tenant):
        """The company was deleted in SynTrace: all of its graph goes, meetings, knowledge and GitHub included."""
        def require_deleted():
            try:
                lifecycle.revision(tenant)
            except lifecycle.Missing:
                return
            # A late deletion event must never erase a restored organization.
            raise lifecycle.Inactive("organization is no longer missing")

        def purge_batch(tx):
            require_deleted()
            removed = ingest.delete_tenant(tx, tenant)
            require_deleted()
            return removed

        while True:
            with self.session_factory() as session:
                if not lifecycle.execute_write(session, purge_batch):
                    break
        self.catalog.forget(tenant)

    def _companies_snapshot(self, event):
        """The backend's full list of companies (sent when it starts and once a day): the graph of every
        company not in it is deleted, for a company removed without CompanyDeleted (a database reset).
        A company whose data changed here after the list was made is spared (the list could predate it)."""
        payload = event.get("payload") or {}
        ids = payload.get("companyIds")
        if payload.get("complete") is not True or not isinstance(ids, list) \
                or not all(isinstance(i, str) and i.strip() for i in ids):
            return Decision("dead", "CompaniesSnapshot needs payload.companyIds (strings) and complete: true")
        made = _parse_time(payload.get("generatedAtUtc") or event.get("receivedAtUtc"))
        if made is None:
            return Decision("dead", "CompaniesSnapshot needs payload.generatedAtUtc")
        if datetime.now(timezone.utc) - made > SNAPSHOT_MAX_AGE:
            log.warning("companies snapshot from %s is too old: ignored", made.isoformat())
            return Decision("ack")
        keep = {i.strip() for i in ids}

        def sweep():
            with self.session_factory() as session:
                found = session.execute_read(lambda tx: ingest.tenants_in_graph(tx))
            for tenant in sorted(set(found) - keep):
                with self.session_factory() as session:
                    row = session.execute_read(lambda tx: tx.run(cache_version.CHANGED, tenant=tenant).single())
                changed = _parse_time(row["at"]) if row else None
                if changed is not None and changed > made:
                    log.warning("company %s changed after the snapshot: kept", tenant)
                    continue
                log.warning("company %s is not in the backend any more: deleting its graph", tenant)
                self._delete_if_missing(tenant)
        return self._guard(sweep)

    def _disconnect(self, tenant):
        while True:
            with self.session_factory() as session:
                if not lifecycle.execute_write(session, lambda tx: ingest.delete_tenant(tx, tenant, keep_labels=ingest.MEETING_LABELS)):
                    break
        self.catalog.forget(tenant)


# CompanyDeleted removes the company and CompaniesSnapshot is about all companies: no cache bump after them
COMPANY_EVENTS = ("CompanyDeleted", "CompaniesSnapshot")
# a snapshot read long after it was made (a backlog) may miss companies created since: it is skipped
SNAPSHOT_MAX_AGE = timedelta(minutes=int(os.getenv("AI_COMPANIES_SNAPSHOT_MAX_AGE_MINUTES", "30")))


def _parse_time(value):
    """An ISO time (Z or offset; Neo4j's toString(datetime) included) -> aware datetime, or None."""
    if not isinstance(value, str) or not value.strip():
        return None
    text = value.strip().replace("Z", "+00:00")
    text = re.sub(r"\[[^\]]*\]$", "", text)   # Neo4j may add a zone name: 2026-12-03T10:00:00Z[UTC]
    text = re.sub(r"(\.\d{6})\d+", r"\1", text)   # Python takes at most microseconds
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def _is_retryable(exc):
    return rel.is_transient(exc)


def retry_count(properties):
    headers = (properties.headers if properties else None) or {}
    try:
        return int(headers.get(RETRY_HEADER, 0))
    except (TypeError, ValueError):
        return 0


def route(decision, retries, max_retries):
    """-> (exchange attribute on Settings or None, routing key, header updates)."""
    if decision.action == "ack":
        return None, None, {}
    if decision.action == "retry" and retries < max_retries:
        return "retry_exchange", RETRY_ROUTING_KEY, {RETRY_HEADER: retries + 1}
    reason = decision.reason if decision.action == "dead" else f"retries exhausted: {decision.reason}"
    return "dead_exchange", DEAD_ROUTING_KEY, {"x-dead-letter-reason": reason[:500]}


def declare_topology(channel, s):
    channel.exchange_declare(s.exchange, "topic", durable=True)
    channel.queue_declare(s.queue, durable=True)
    for binding in s.bindings:
        channel.queue_bind(s.queue, s.exchange, binding)
    channel.exchange_declare(s.retry_exchange, "direct", durable=True)
    channel.queue_declare(s.retry_queue, durable=True, arguments={
        "x-message-ttl": s.retry_ttl_ms, "x-dead-letter-exchange": "",
        "x-dead-letter-routing-key": s.queue})
    channel.queue_bind(s.retry_queue, s.retry_exchange, RETRY_ROUTING_KEY)
    channel.exchange_declare(s.dead_exchange, "direct", durable=True)
    channel.queue_declare(s.dead_queue, durable=True)
    channel.queue_bind(s.dead_queue, s.dead_exchange, DEAD_ROUTING_KEY)


def connect(s):
    return pika.BlockingConnection(pika.ConnectionParameters(
        host=s.host, port=s.port, virtual_host=s.vhost, heartbeat=60,
        credentials=pika.PlainCredentials(s.user, s.password)))


class Consumer:
    def __init__(self, processor=None, settings=None, declare=None):
        self.processor = processor or EventProcessor()
        self.settings = settings or Settings()
        self.declare = declare   # a queue this service owns declares its topology on every connect
        self.stopping = False
        self._executor = ThreadPoolExecutor(max_workers=1)

    def stop(self, *_):
        self.stopping = True

    def _finish(self, channel, method, properties, body, decision):
        exchange, routing_key, headers = route(decision, retry_count(properties), self.settings.max_retries)
        if exchange:
            log.warning("event %s -> %s", properties.message_id, routing_key)
            channel.basic_publish(
                getattr(self.settings, exchange), routing_key, body,
                properties=pika.BasicProperties(
                    content_type=properties.content_type, delivery_mode=2,
                    message_id=properties.message_id, correlation_id=properties.correlation_id,
                    headers={**(properties.headers or {}), **headers}),
                mandatory=True)
        channel.basic_ack(method.delivery_tag)

    def run_once(self):
        """Consume until stopped or the connection drops."""
        connection = connect(self.settings)
        try:
            channel = connection.channel()
            channel.confirm_delivery()
            if self.declare:
                self.declare(channel, self.settings)
            elif os.getenv("AI_DECLARE_TOPOLOGY") == "1":
                declare_topology(channel, self.settings)
            channel.basic_qos(prefetch_count=1)
            log.info("consuming %s", self.settings.queue)
            for method, properties, body in channel.consume(self.settings.queue, inactivity_timeout=1):
                if self.stopping:
                    break
                if method is None:
                    continue
                if getattr(self.processor, "historical", False) is True:
                    job = self._executor.submit(self.processor.process, body, getattr(properties, "correlation_id", None))
                else:
                    job = self._executor.submit(self.processor.process, body)
                # A worker finishing does not wake Pika's I/O loop. Wait on the
                # future itself and pump heartbeats on the connection thread
                # only while a slow graph write is still outstanding.
                while wait((job,), timeout=0.25).not_done:
                    connection.process_data_events(time_limit=0)
                try:
                    decision = job.result()
                except Exception as exc:   # a bug here must park the message, not lose it
                    decision = Decision("retry", f"{type(exc).__name__}: {exc}")
                self._finish(channel, method, properties, body, decision)
            channel.cancel()
        finally:
            if connection.is_open:
                connection.close()

    def run(self):
        while not self.stopping:
            try:
                self.run_once()
            except pika.exceptions.AMQPError as exc:
                log.error("RabbitMQ connection lost (%s); reconnecting in 10s", type(exc).__name__)
                time.sleep(10)


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    embeddings = EmbeddingWorker()
    embeddings.start()
    configs = jira_settings()
    split = len(configs) == 2
    consumers = [Consumer(EventProcessor(embed=embeddings.request,
                   historical=s.queue == "syntrace.ai.jira.backfill", split=split), s)
                 for s in configs]
    consumer = consumers[0]
    for extra in consumers[1:]:
        threading.Thread(target=extra.run, name="jira-backfill-consumer", daemon=True).start()
    if os.getenv("GITHUB_CONSUMER", "1") == "1":   # GitHub events on their own connection and thread
        from syntrace_ai.workers import github_consumer
        github = github_consumer.consumer(embed=embeddings.request)
        consumers.append(github)
        threading.Thread(target=github.run, name="github-consumer", daemon=True).start()

    def stop(*_):
        for c in consumers:
            c.stop()
    signal.signal(signal.SIGINT, stop)
    signal.signal(signal.SIGTERM, stop)
    consumer.run()


if __name__ == "__main__":
    main()
