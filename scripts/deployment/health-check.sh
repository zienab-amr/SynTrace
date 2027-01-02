#!/usr/bin/env bash

set -Eeuo pipefail

MODE="${1:-final}"
state="$HOME/.syntrace-deployment"
if [[ -z "${CAPTURE_REQUIRED:-}" && -f "$state/capture-required" ]]; then CAPTURE_REQUIRED=1; fi
if [[ -z "${TRACE_REQUIRED:-}" && -f "$state/trace-absent" ]]; then TRACE_REQUIRED=0; fi
if [[ "$MODE" != "final" && "$MODE" != "--pre-deploy" ]]; then
    echo "ERROR: Unknown health-check mode." >&2
    exit 2
fi

check_http() {
    local NAME="$1"
    local URL="$2"
    local ATTEMPTS="${3:-30}"
    local DEADLINE=$((SECONDS + 420))

    echo "Checking $NAME..."

    for ((i=1; i<=ATTEMPTS && SECONDS<DEADLINE; i++)); do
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

        if [[ "$STATUS" == "running/healthy" || ( "$STATUS" == "running/none" && "$NAME" != syntrace-ai-capture-1 ) ]]; then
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

# AI startup took 340s with intent warmup enabled while Jira embeddings were running on staging.
# Give a newly started AI process up to seven minutes to become ready.
# Retain the shorter check for the existing service before deployment.
ai_attempts=30
if [[ "$MODE" == final ]]; then ai_attempts=140; fi
check_http "AI Service Readiness" "http://127.0.0.1:8000/health" "$ai_attempts"

CONTAINERS=(
    syntrace-backend-1
    syntrace-worker-1
    syntrace-ai-service-1
    syntrace-ai-consumer-1
    syntrace-ai-knowledge-worker-1
    syntrace-ai-traceability-worker-1
    syntrace-react-web-1
    syntrace-flutter-web-1
    syntrace-gateway-1
    syntrace-sqlserver
    syntrace-rabbitmq
    syntrace-neo4j-1
    syntrace-ollama-1
)

if [[ "$MODE" == final && "${CAPTURE_REQUIRED:-0}" == 1 ]]; then
    CONTAINERS+=(syntrace-ai-capture-1)
fi

for CONTAINER in "${CONTAINERS[@]}"; do
    if [[ "$CONTAINER" == syntrace-ai-traceability-worker-1 && "${TRACE_REQUIRED:-1}" == 0 ]]; then
        continue
    fi
    if [[ "$MODE" == "--pre-deploy" && "$CONTAINER" == "syntrace-worker-1" ]]; then
        echo "INFO: Existing worker health does not block a corrective release; final checks still require a stable worker."
        continue
    fi
    if [[ "$MODE" == "--pre-deploy" && "$CONTAINER" == "syntrace-ai-traceability-worker-1" ]] &&
       ! docker inspect "$CONTAINER" >/dev/null 2>&1; then
        echo "INFO: $CONTAINER is absent before this release; first-time creation is allowed."
        continue
    fi
    check_container "$CONTAINER"
done

if [[ "$MODE" == "final" ]]; then
    if ! curl -fsS --max-time 5 "http://127.0.0.1:8081/health/push" >/dev/null 2>&1; then
        echo "WARN: Push configuration is unavailable; core deployment checks continue."
    else
        echo "PASS: Push configuration (disabled or valid local credentials)"
    fi

    echo "Checking internal API isolation at the public gateway..."
    for PATH_SUFFIX in \
        '/api/internal/meetings/active' \
        '/api/internal/knowledge/companies' \
        '/api/internal/traceability/contract' \
        '/api/internal/identities' \
        '/api/internal/organizations/isolation-probe/lifecycle' \
        '/API/INTERNAL/meetings/active' \
        '/api/%69nternal/meetings/active'; do
        HTTP_STATUS=$(curl --path-as-is -sS --max-time 5 -o /dev/null -w '%{http_code}' \
            "http://127.0.0.1:8082$PATH_SUFFIX" || true)
        if [[ "$HTTP_STATUS" != "404" ]]; then
            echo "FAIL: Public internal API isolation ($PATH_SUFFIX: $HTTP_STATUS)"
            exit 1
        fi
    done
    echo "PASS: Internal API routes are hidden at the public gateway"
    for PATH_SUFFIX in /scalar /scalar/v1 /openapi/v1.json /swagger /health/rbac /health/push; do
        HTTP_STATUS=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:8082$PATH_SUFFIX" || true)
        [[ "$HTTP_STATUS" == "404" ]] || { echo "FAIL: public diagnostic exposure ($PATH_SUFFIX: $HTTP_STATUS)"; exit 1; }
    done
    echo "PASS: Sensitive diagnostics hidden at the gateway"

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
