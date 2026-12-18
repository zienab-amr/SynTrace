"""Integration check against TraceabilityHost and a disposable graph."""
import os
import time
import requests


def main():
    if os.getenv("NEO4J_INTEGRATION") != "1" or not os.getenv("NEO4J_URI", "").startswith("bolt://127.0.0.1:"):
        raise RuntimeError("Use an isolated local Neo4j test database")
    from syntrace_ai.graph.query_engine import get_driver
    from syntrace_ai.workers import traceability_sync as store
    from syntrace_ai.workers.traceability_worker import Backend

    url = "http://127.0.0.1:18993"
    os.environ["KNOWLEDGE_API_URL"] = url
    os.environ["AI_API_KEY"] = os.environ["TRACE_TEST_KEY"]
    headers = {"X-Internal-Api-Key": os.environ["TRACE_TEST_KEY"]}
    for _ in range(60):
        try:
            result = requests.get(url + "/fixture", headers=headers, timeout=3)
            result.raise_for_status()
            break
        except requests.ConnectionError:
            time.sleep(1)
    else:
        raise RuntimeError("Test host unavailable")
    tenant = result.text
    assert len(tenant) == 32 and tenant.isalnum()
    driver = get_driver()
    backend = Backend()
    try:
        store.ensure_schema(driver)
        last = None
        for expected in (1, 1, 0):
            if not expected:
                requests.post(url + "/fixture/withdraw", headers=headers, timeout=15).raise_for_status()
            # Migrations install change triggers. One business operation can
            # advance the global identity sequence by more than one.
            snapshot = backend.get("contract", companyId=tenant)
            assert snapshot["companyId"] == tenant and snapshot["contractVersion"] == 1
            cursor = snapshot["highWatermark"]
            assert type(cursor) is int and cursor > 0
            if last is not None:
                assert (cursor == last if expected else cursor > last), (last, cursor)
            store.sync_company(backend, driver, tenant)
            with driver.session() as session:
                row = session.run(
                    "MATCH (c:TraceabilityCheckpoint {tenant_id:$t}) "
                    "OPTIONAL MATCH (r:TraceCurrent {tenant_id:$t}) "
                    "RETURN c.cursor AS cursor,count(r) AS total", t=tenant).single()
                assert row and row["total"] == expected and row["cursor"] == cursor, row
                last = cursor
        print("PASS publication, replay and withdrawal through the internal HTTP contract")
    finally:
        backend.close()
        driver.close()


if __name__ == "__main__":
    main()
