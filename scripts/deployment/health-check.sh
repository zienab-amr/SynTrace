#!/usr/bin/env bash

set -Eeuo pipefail

MODE="${1:-final}"
if [[ "$MODE" != "final" && "$MODE" != "--pre-deploy" ]]; then
    echo "ERROR: Unknown health-check mode." >&2
    exit 2
fi

check_http() {
    local NAME="$1"
    local URL="$2"
    local ATTEMPTS="${3:-30}"

    echo "Checking $NAME..."

    for ((i=1; i<=ATTEMPTS; i++)); do
        if curl -fsS --max-time 5 "$URL" >/dev/null 2>&1; then
            echo "PASS: $NAME"
            return 0
        fi

        sleep 3
    done

    echo "FAIL: $NAME"
    return 1
}

check_container() {
    local NAME="$1"
    local STATUS

    for ((i=1; i<=60; i++)); do

        STATUS=$(docker inspect "$NAME"             --format '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}'             2>/dev/null || true)

        if [[ "$STATUS" == "running/healthy" || "$STATUS" == "running/none" ]]; then
            echo "PASS: $NAME ($STATUS)"
            return 0
        fi

        sleep 3
    done

    echo "FAIL: $NAME ($STATUS)"
    return 1
}

echo "===== SynTrace Health Checks ====="

check_http "Backend Readiness" \
    "http://127.0.0.1:8081/health/ready"

check_http "Gateway Backend Readiness" \
    "http://127.0.0.1:8082/health/ready"

check_http "React Dashboard" \
    "http://127.0.0.1:8082/web/"

check_http "Flutter Application" \
    "http://127.0.0.1:8082/"

check_http "AI Service Readiness" "http://127.0.0.1:8000/health"

CONTAINERS=(
    syntrace-backend-1
    syntrace-worker-1
    syntrace-ai-service-1
    syntrace-ai-consumer-1
    syntrace-ai-knowledge-worker-1
    syntrace-react-web-1
    syntrace-flutter-web-1
    syntrace-gateway-1
    syntrace-sqlserver
    syntrace-rabbitmq
    syntrace-neo4j-1
    syntrace-ollama-1
)

for CONTAINER in "${CONTAINERS[@]}"; do
    if [[ "$MODE" == "--pre-deploy" && "$CONTAINER" == "syntrace-worker-1" ]]; then
        echo "INFO: Existing worker health does not block a corrective release; final checks still require a stable worker."
        continue
    fi
    check_container "$CONTAINER"
done

if [[ "$MODE" == "final" ]]; then
    echo "Checking worker stability..."
    for ((i=1; i<=7; i++)); do
        STATE=$(docker inspect syntrace-worker-1 --format '{{.State.Status}}/{{.RestartCount}}/{{.State.OOMKilled}}' 2>/dev/null || true)
        if [[ "$STATE" != "running/0/false" ]]; then
            echo "FAIL: Worker is not stable ($STATE)"
            exit 1
        fi
        if (( i < 7 )); then sleep 5; fi
    done
    echo "PASS: Worker remained running without restart"
fi

echo "===== All Health Checks PASSED ====="
