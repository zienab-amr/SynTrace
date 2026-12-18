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

printf 'services:\n' > "$OVERRIDE"

SERVICES=()
ABSENT_SERVICES=()
MANIFEST_ENTRIES=0
declare -A SEEN=()

while IFS=$'\t' read -r SERVICE IMAGE_ID TAG; do
    [[ -z "${SERVICE:-}" || "$SERVICE" == "Service" ]] && continue

    MANIFEST_ENTRIES=$((MANIFEST_ENTRIES + 1))

    case "$SERVICE" in
        backend|worker|ai-service|ai-consumer|ai-knowledge-worker|ai-traceability-worker|ai-capture|react-web|flutter-web|gateway)
            ;;
        *)
            echo "ERROR: Unexpected service in rollback manifest: $SERVICE"
            exit 1
            ;;
    esac

    if [[ -n "${SEEN[$SERVICE]:-}" ]]; then
        echo "ERROR: Duplicate rollback service: $SERVICE"
        exit 1
    fi
    SEEN[$SERVICE]=1
    if [[ "$IMAGE_ID" == "ABSENT" ]]; then
        if [[ "$SERVICE" != "ai-traceability-worker" && "$SERVICE" != "ai-capture" ]]; then
            echo "ERROR: Only optional workers may be absent in this release manifest."
            exit 1
        fi
        ABSENT_SERVICES+=("$SERVICE")
        echo "Rollback will restore pre-release absence: $SERVICE"
        continue
    fi

    if [[ -z "${TAG:-}" || -z "${IMAGE_ID:-}" ]]; then
        echo "ERROR: Incomplete rollback entry for $SERVICE"
        exit 1
    fi

    ACTUAL_ID=$(docker image inspect "$TAG" --format '{{.Id}}')
    if [[ "$ACTUAL_ID" != "$IMAGE_ID" ]]; then
        echo "ERROR: Rollback image mismatch for $SERVICE"
        exit 1
    fi

    printf '  %s:\n    image: %s\n    build: !reset null\n' "$SERVICE" "$TAG" >> "$OVERRIDE"
    SERVICES+=("$SERVICE")
done < "$MANIFEST"

# Legacy manifests predate capture and list all nine original services.
if [[ -z "${SEEN[ai-capture]:-}" ]]; then
    ABSENT_SERVICES+=(ai-capture)
    MANIFEST_ENTRIES=$((MANIFEST_ENTRIES + 1))
fi
if [[ "$MANIFEST_ENTRIES" -ne 10 ]]; then
    echo "ERROR: Incomplete or unexpected rollback manifest."
    exit 1
fi

if [[ " ${SERVICES[*]} " != *" backend "* || " ${SERVICES[*]} " != *" gateway "* ]]; then
    echo "ERROR: Rollback manifest must contain backend and gateway images."
    exit 1
fi

COMPOSE=(
    docker compose
    -f docker-compose.yml
    -f "$OVERRIDE"
    --profile ai
    --profile web
    --profile capture
)

export CAPTURE_REQUIRED=0 TRACE_REQUIRED=1
if [[ " ${ABSENT_SERVICES[*]} " == *" ai-traceability-worker "* ]]; then TRACE_REQUIRED=0; fi
if [[ " ${SERVICES[*]} " == *" ai-capture "* ]]; then
    CAPTURE_REQUIRED=$("${COMPOSE[@]}" config --format json | python3 scripts/deployment/capture_config.py)
    [[ "$CAPTURE_REQUIRED" == 1 ]] || { echo "Restore previous capture settings before rollback."; exit 1; }
fi
"${COMPOSE[@]}" config --quiet
echo "===== Rollback Configuration Validated ====="

if [[ "${ROLLBACK_EXECUTE:-false}" != "true" ]]; then
    echo "Dry run completed. No containers changed."
    exit 0
fi

echo "===== Rolling Back Application Services ====="
"${COMPOSE[@]}" stop "${SERVICES[@]}"

for SERVICE in "${ABSENT_SERVICES[@]}"; do
    CONTAINER_IDS=$("${COMPOSE[@]}" ps -aq "$SERVICE")
    if [[ -n "$CONTAINER_IDS" ]]; then
        "${COMPOSE[@]}" rm -sf "$SERVICE"
    fi
done

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate backend

for ((i=1; i<=60; i++)); do
    if curl -fsS --max-time 5 http://127.0.0.1:8081/health/ready >/dev/null 2>&1; then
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

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate "${START_SERVICES[@]}"

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate gateway

./scripts/deployment/health-check.sh
if [[ "$TRACE_REQUIRED" == 0 ]]; then
    touch "$STATE_DIR/trace-absent"
else
    rm -f "$STATE_DIR/trace-absent"
fi
if [[ "$CAPTURE_REQUIRED" == 1 ]]; then
    touch "$STATE_DIR/capture-required"
else
    rm -f "$STATE_DIR/capture-required"
fi
echo "===== APPLICATION ROLLBACK SUCCESSFUL ====="
