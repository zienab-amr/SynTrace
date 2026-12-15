"""A company removed from SynTrace leaves nothing in the graph: CompanyDeleted and CompaniesSnapshot.

The unit tests need nothing. The Neo4j tests run with NEO4J_INTEGRATION=1 and NEO4J_*; they write inside
one transaction that is rolled back, and only look at their own test companies.
"""
from organization_fixture import active_organization as setUpModule
import json
import os
import unittest
import uuid
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

from dotenv import load_dotenv

from syntrace_ai.graph import ingest
from syntrace_ai.workers import ai_consumer as ac

load_dotenv()

READY = os.getenv("NEO4J_INTEGRATION") == "1" and bool(os.getenv("NEO4J_URI"))


def now(minutes=0):
    return (datetime.now(timezone.utc) + timedelta(minutes=minutes)).isoformat()


def event(kind, company="company-1", **payload):
    return json.dumps({"eventId": uuid.uuid4().hex, "eventType": kind, "companyId": company,
                       "payload": payload}).encode()


class Catalog:
    def __init__(self):
        self.forgot = []

    def forget(self, tenant):
        self.forgot.append(tenant)


class TxSession:
    """A session whose reads and writes all go through one transaction (rolled back by the test)."""

    def __init__(self, tx):
        self.tx = tx

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return False

    def execute_write(self, work):
        return work(self.tx)

    def execute_read(self, work):
        return work(self.tx)


class FakeGraph:
    """Nodes as (tenant, label) pairs, plus each company's last change time."""

    def __init__(self, nodes, changed=None):
        self.nodes = list(nodes)
        self.changed = changed or {}
        self.bumped = []

    def tenants(self, _tx):
        return sorted({t for t, _ in self.nodes})

    def delete(self, _tx, tenant, limit=1000, keep_labels=()):
        before = len(self.nodes)
        self.nodes = [(t, l) for t, l in self.nodes if t != tenant or l in keep_labels]
        return before - len(self.nodes)

    def run(self, query, **params):
        graph = self

        class Result:
            def single(self):
                at = graph.changed.get(params.get("tenant"))
                return {"at": at} if at else None

            def consume(self):
                graph.bumped.append(params.get("tenant"))
        return Result()


class UnitTests(unittest.TestCase):
    def setUp(self):
        self.graph = FakeGraph([("A", "WorkItem"), ("A", "MeetingItem"), ("A", "Commit"), ("A", "CacheVersion"),
                                ("B", "WorkItem"), ("B", "MeetingItem")])
        self.catalog = Catalog()
        self.p = ac.EventProcessor(lambda: TxSession(self.graph), self.catalog)
        self.patches = [patch.object(ingest, "tenants_in_graph", self.graph.tenants),
                        patch.object(ingest, "delete_tenant", self.graph.delete)]
        for p in self.patches:
            p.start()

    def tearDown(self):
        for p in self.patches:
            p.stop()

    @patch("syntrace_ai.lifecycle.revision", side_effect=ac.lifecycle.Missing("deleted"))
    def test_company_deleted_removes_all_its_nodes_meetings_and_github_included(self, _revision):
        self.assertEqual(self.p.process(event("CompanyDeleted", "A")).action, "ack")
        self.assertEqual(self.graph.nodes, [("B", "WorkItem"), ("B", "MeetingItem")])
        self.assertEqual(self.catalog.forgot, ["A"])
        self.assertNotIn("A", self.graph.bumped)   # no CacheVersion node left behind

    def test_disconnect_still_keeps_meetings_and_github(self):
        self.assertEqual(self.p.process(event("CompanyDisconnected", "A")).action, "ack")
        self.assertIn(("A", "MeetingItem"), self.graph.nodes)
        self.assertIn(("A", "Commit"), self.graph.nodes)
        self.assertNotIn(("A", "WorkItem"), self.graph.nodes)

    @patch("syntrace_ai.lifecycle.revision", side_effect=ac.lifecycle.Missing("deleted"))
    def test_snapshot_deletes_companies_the_backend_no_longer_has(self, _revision):
        decision = self.p.process(event("CompaniesSnapshot", "*", companyIds=["B"], complete=True,
                                        generatedAtUtc=now()))
        self.assertEqual(decision.action, "ack")
        self.assertEqual({t for t, _ in self.graph.nodes}, {"B"})
        self.assertNotIn("*", self.graph.bumped)

    @patch("syntrace_ai.lifecycle.revision", side_effect=ac.lifecycle.Missing("deleted"))
    def test_an_empty_complete_snapshot_after_a_database_reset_deletes_every_company(self, _revision):
        self.p.process(event("CompaniesSnapshot", "*", companyIds=[], complete=True, generatedAtUtc=now()))
        self.assertEqual(self.graph.nodes, [])

    def test_a_company_that_changed_after_the_snapshot_was_made_is_kept(self):
        self.graph.changed["A"] = now(+1)   # its first Jira import reached us after the list was made
        self.p.process(event("CompaniesSnapshot", "*", companyIds=["B"], complete=True, generatedAtUtc=now()))
        self.assertIn(("A", "WorkItem"), self.graph.nodes)

    def test_an_old_snapshot_from_a_backlog_is_ignored(self):
        decision = self.p.process(event("CompaniesSnapshot", "*", companyIds=["B"], complete=True,
                                        generatedAtUtc=now(-120)))
        self.assertEqual(decision.action, "ack")
        self.assertIn(("A", "WorkItem"), self.graph.nodes)

    def test_an_incomplete_or_broken_snapshot_deletes_nothing(self):
        for payload in ({"companyIds": ["B"], "generatedAtUtc": now()},                     # complete missing
                        {"companyIds": "B", "complete": True, "generatedAtUtc": now()},     # not a list
                        {"companyIds": ["B", ""], "complete": True, "generatedAtUtc": now()},
                        {"companyIds": ["B"], "complete": True}):                           # no time
            self.assertEqual(self.p.process(event("CompaniesSnapshot", "*", **payload)).action, "dead")
        self.assertEqual(len(self.graph.nodes), 6)

    def test_company_deleted_needs_a_company(self):
        self.assertEqual(self.p.process(event("CompanyDeleted", "")).action, "dead")
        self.assertEqual(len(self.graph.nodes), 6)

    def test_time_parsing(self):
        self.assertIsNotNone(ac._parse_time("2026-12-03T10:00:00.123456789Z[UTC]"))
        self.assertEqual(ac._parse_time("2026-12-03T12:00:00+02:00"), ac._parse_time("2026-12-03T10:00:00Z"))
        self.assertIsNone(ac._parse_time("yesterday"))


@unittest.skipUnless(READY, "requires NEO4J_INTEGRATION=1 and an available Neo4j database")
class Neo4jTests(unittest.TestCase):
    def setUp(self):
        from neo4j import GraphDatabase
        self.driver = GraphDatabase.driver(os.getenv("NEO4J_URI"),
                                           auth=(os.getenv("NEO4J_USER"), os.getenv("NEO4J_PASSWORD")))
        self.session = self.driver.session()
        self.tx = self.session.begin_transaction()
        self.a, self.b = ("purge-" + uuid.uuid4().hex for _ in range(2))
        for tenant in (self.a, self.b):
            self.tx.run("CREATE (:WorkItem {uid: $t + ':w', tenant_id: $t}), "
                        "(:MeetingItem {uid: $t + ':m', tenant_id: $t}), "
                        "(:Commit {uid: $t + ':c', tenant_id: $t})", t=tenant)
        self.p = ac.EventProcessor(lambda: TxSession(self.tx), Catalog())

    def tearDown(self):
        self.tx.rollback()
        self.tx.close()
        self.session.close()
        self.driver.close()

    def left(self):
        rows = self.tx.run("MATCH (n) WHERE n.tenant_id IN [$a, $b] RETURN n.tenant_id AS t, labels(n)[0] AS l",
                           a=self.a, b=self.b)
        return sorted((r["t"], r["l"]) for r in rows)

    @patch("syntrace_ai.lifecycle.revision", side_effect=ac.lifecycle.Missing("deleted"))
    def test_company_deleted(self, _revision):
        self.assertEqual(self.p.process(event("CompanyDeleted", self.a)).action, "ack")
        self.assertEqual({t for t, _ in self.left()}, {self.b})

    @patch("syntrace_ai.lifecycle.revision", side_effect=ac.lifecycle.Missing("deleted"))
    def test_snapshot_sweep_only_sees_the_test_companies(self, _revision):
        # the lab graph holds other companies: the sweep is limited to the two made here
        everyone = ingest.tenants_in_graph   # the real one: the patched name below would call itself
        mine = lambda tx: [t for t in everyone(tx) if t in (self.a, self.b)]
        with patch.object(ingest, "tenants_in_graph", mine):
            decision = self.p.process(event("CompaniesSnapshot", "*", companyIds=[self.b], complete=True,
                                            generatedAtUtc=now()))
        self.assertEqual(decision.action, "ack")
        self.assertEqual({t for t, _ in self.left()}, {self.b})
        self.assertEqual(len(self.left()), 3)


if __name__ == "__main__":
    unittest.main()
