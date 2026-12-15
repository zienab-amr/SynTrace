#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

cd "$(dirname "${BASH_SOURCE[0]}")/../.."

STATE_DIR="$HOME/.syntrace-deployment"

MANIFEST="${1:-$STATE_DIR/latest-rollback.tsv}"

if [[ ! -f "$MANIFEST" ]]; then
    echo "ERROR: Rollback manifest not found."
    exit 1
fi

OVERRIDE=$(mktemp "$STATE_DIR/rollback-XXXXXX.yml")

trap 'rm -f "$OVERRIDE"' EXIT

echo "services:" > "$OVERRIDE"

SERVICES=()
ABSENT_SERVICES=()
MANIFEST_ENTRIES=0

while IFS=

    if [[ "$ACTUAL_ID" != "$IMAGE_ID" ]]; then
        echo "ERROR: Rollback image mismatch for $SERVICE"
        exit 1
    fi

    printf '  %s:\n    image: %s\n    build: !reset null\n' \
        "$SERVICE" "$TAG" >> "$OVERRIDE"

    SERVICES+=("$SERVICE")

done < "$MANIFEST"

if [[ "$MANIFEST_ENTRIES" -ne 9 ]]; then
    echo "ERROR: Incomplete rollback manifest."
    exit 1
fi

COMPOSE=(
    docker compose
    -f docker-compose.yml
    -f "$OVERRIDE"
    --profile ai
    --profile web
)

"${COMPOSE[@]}" config --quiet

echo "===== Rollback Configuration Validated ====="

if [[ "${ROLLBACK_EXECUTE:-false}" != "true" ]]; then
    echo "Dry run completed. No containers changed."
    exit 0
fi

echo "===== Rolling Back Application Services ====="

if [[ "${#SERVICES[@]}" -gt 0 ]]; then
    "${COMPOSE[@]}" stop "${SERVICES[@]}"
fi

for SERVICE in "${ABSENT_SERVICES[@]}"; do
    "${COMPOSE[@]}" rm -sf "$SERVICE"
done

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate backend

for ((i=1; i<=60; i++)); do
    if curl -fsS --max-time 5 \
        http://127.0.0.1:8081/health/ready >/dev/null 2>&1; then
        break
    fi

    if (( i == 60 )); then
        echo "ERROR: Rollback backend readiness failed."
        exit 1
    fi

    sleep 3
done

START_SERVICES=()
for SERVICE in "${SERVICES[@]}"; do
    case "$SERVICE" in
        backend|gateway) ;;
        *) START_SERVICES+=("$SERVICE") ;;
    esac
done

if [[ "${#START_SERVICES[@]}" -gt 0 ]]; then
    "${COMPOSE[@]}" up -d \
        --no-deps --no-build --pull never \
        --force-recreate "${START_SERVICES[@]}"
fi

if [[ " ${SERVICES[*]} " == *" gateway "* ]]; then
    "${COMPOSE[@]}" up -d \
        --no-deps --no-build --pull never \
        --force-recreate gateway
fi

./scripts/deployment/health-check.sh

echo "===== APPLICATION ROLLBACK SUCCESSFUL ====="
\t' read -r SERVICE IMAGE_ID TAG; do

    [[ "$SERVICE" == "Service" ]] && continue
    ((MANIFEST_ENTRIES+=1))

    if [[ "$IMAGE_ID" == "ABSENT" ]]; then
        ABSENT_SERVICES+=("$SERVICE")
        echo "Rollback will restore pre-release absence: $SERVICE"
        continue
    fi

    ACTUAL_ID=$(docker image inspect "$TAG" --format '{{.Id}}')

    if [[ "$ACTUAL_ID" != "$IMAGE_ID" ]]; then
        echo "ERROR: Rollback image mismatch for $SERVICE"
        exit 1
    fi

    printf '  %s:\n    image: %s\n    build: !reset null\n' \
        "$SERVICE" "$TAG" >> "$OVERRIDE"

    SERVICES+=("$SERVICE")

done < "$MANIFEST"

if [[ "${#SERVICES[@]}" -ne 9 ]]; then
    echo "ERROR: Incomplete rollback manifest."
    exit 1
fi

COMPOSE=(
    docker compose
    -f docker-compose.yml
    -f "$OVERRIDE"
    --profile ai
    --profile web
)

"${COMPOSE[@]}" config --quiet

echo "===== Rollback Configuration Validated ====="

if [[ "${ROLLBACK_EXECUTE:-false}" != "true" ]]; then
    echo "Dry run completed. No containers changed."
    exit 0
fi

echo "===== Rolling Back Application Services ====="

"${COMPOSE[@]}" stop \
    gateway worker ai-consumer ai-knowledge-worker \
    ai-traceability-worker ai-service backend react-web flutter-web

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate backend

for ((i=1; i<=60; i++)); do
    if curl -fsS --max-time 5 \
        http://127.0.0.1:8081/health/ready >/dev/null 2>&1; then
        break
    fi

    if (( i == 60 )); then
        echo "ERROR: Rollback backend readiness failed."
        exit 1
    fi

    sleep 3
done

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate \
    worker ai-service ai-consumer ai-knowledge-worker \
    ai-traceability-worker react-web flutter-web

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate gateway

./scripts/deployment/health-check.sh

echo "===== APPLICATION ROLLBACK SUCCESSFUL ====="
