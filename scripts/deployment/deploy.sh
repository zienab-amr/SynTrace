#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

cd "$(dirname "${BASH_SOURCE[0]}")/../.."

export RELEASE_TAG="${1:?Usage: deploy.sh COMMIT_SHA}"

if [[ ! "$RELEASE_TAG" =~ ^[0-9a-f]{40}$ ]]; then
    echo "ERROR: Invalid release SHA."
    exit 1
fi

STATE_DIR="$HOME/.syntrace-deployment"
mkdir -p "$STATE_DIR"

exec 9>"$STATE_DIR/deployment.lock"

if ! flock -n 9; then
    echo "ERROR: Another deployment is running."
    exit 1
fi

COMPOSE=(
    docker compose
    -f docker-compose.yml
    -f docker-compose.prod.yml
    --profile ai
    --profile web
    --profile capture
)

PHASE="Preparation"

trap 'echo "Deployment stopped during $PHASE. Manual review required." >&2' ERR

[[ $(git branch --show-current) == sprint-6 && $(git rev-parse HEAD) == "$RELEASE_TAG" ]]
CURRENT=$(cat "$STATE_DIR/current-release")
[[ "$CURRENT" =~ ^[0-9a-f]{40}$ ]]
git merge-base --is-ancestor "$CURRENT" HEAD
git diff --quiet "$CURRENT" HEAD -- ':(icase,glob)**/migrations/**' ':(icase,glob)**/*.sql' docker-compose.yml docker-compose.prod.yml

echo "===== Deploying SynTrace: $RELEASE_TAG ====="

PHASE="Configuration Validation"

"${COMPOSE[@]}" config --quiet
CAPTURE_REQUIRED=$("${COMPOSE[@]}" config --format json | python3 scripts/deployment/capture_config.py)
if [[ -f "$STATE_DIR/capture-required" && "$CAPTURE_REQUIRED" != 1 ]]; then
    echo "Capture configuration changed. Manual review required."
    exit 1
fi
export CAPTURE_REQUIRED TRACE_REQUIRED=1
CAPTURE_SERVICES=()
if [[ "$CAPTURE_REQUIRED" == 1 ]]; then
    CAPTURE_SERVICES+=(ai-capture)
fi

AVAILABLE_KB=$(df --output=avail -k . | tail -1)

if (( AVAILABLE_KB < 5 * 1024 * 1024 )); then
    echo "ERROR: Insufficient disk space before pulling release images."
    exit 1
fi

PHASE="Pull Release Images"

"${COMPOSE[@]}" pull \
    backend worker ai-service react-web flutter-web "${CAPTURE_SERVICES[@]}"

PHASE="Pre-deployment Health Checks"

./scripts/deployment/health-check.sh --pre-deploy

# No SQL backup, schema migration, AI setup, volume operation or automatic rollback.
# Only replace application containers. Keep infrastructure running.
PHASE="Start Backend"

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate backend

PHASE="Backend Readiness"

READY=false

for ((i=1; i<=60; i++)); do
    if curl -fsS --max-time 5 \
        http://127.0.0.1:8081/health/ready \
        >/dev/null 2>&1; then

        READY=true
        break
    fi

    sleep 3
done

if [[ "$READY" != "true" ]]; then
    echo "ERROR: Backend readiness failed."
    exit 1
fi

PHASE="Start Workers and AI"

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate \
    worker ai-service ai-consumer ai-knowledge-worker ai-traceability-worker "${CAPTURE_SERVICES[@]}"

PHASE="Start Frontend Services"

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate \
    react-web flutter-web

PHASE="Start Gateway"

"${COMPOSE[@]}" up -d \
    --no-deps --no-build --pull never \
    --force-recreate gateway

PHASE="Final Health Checks"

./scripts/deployment/health-check.sh
if [[ "$CAPTURE_REQUIRED" == 1 ]]; then touch "$STATE_DIR/capture-required"; fi
PHASE="Save Release State"

printf '%s\n' "$RELEASE_TAG" \
    > "$STATE_DIR/current-release.tmp"

mv "$STATE_DIR/current-release.tmp" \
   "$STATE_DIR/current-release"



echo "===== DEPLOYMENT SUCCESSFUL ====="
echo "Release: $RELEASE_TAG"
