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

ROLLBACK_ARMED=false
ROLLBACK_SAFE=true
ROLLBACK_MANIFEST=""

on_exit() {
    local EXIT_CODE=$?

    trap - EXIT

    if [[ "$EXIT_CODE" -ne 0 ]]; then
        echo "DEPLOYMENT FAILED during: $PHASE"

        if [[ "$ROLLBACK_ARMED" == "true" ]]; then

            if [[ "$ROLLBACK_SAFE" == "true" ]]; then
                echo "===== Starting Automatic Rollback ====="

                if ROLLBACK_EXECUTE=true ./scripts/deployment/rollback.sh "$ROLLBACK_MANIFEST"; then
                    echo "Automatic application rollback successful."
                else
                    echo "CRITICAL: Automatic rollback failed."
                fi
            else
                echo "Automatic rollback blocked: database compatibility requires verification."
                echo "Rollback images and database backup retained."
            fi

        fi
    fi

    exit "$EXIT_CODE"
}

trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

read_migrations() {
    "${COMPOSE[@]}" exec -T sqlserver sh -c '
        export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
        /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b         -d SynTraceDB -h -1 -W         -Q "SET NOCOUNT ON; SELECT MigrationId FROM dbo.__EFMigrationsHistory ORDER BY MigrationId;"
    '
}


echo "===== Deploying SynTrace: $RELEASE_TAG ====="

PHASE="Configuration Validation"

"${COMPOSE[@]}" config --quiet
CAPTURE_REQUIRED=$("${COMPOSE[@]}" config --format json | python3 scripts/deployment/capture_config.py)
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
    backend worker migrate ai-service react-web flutter-web "${CAPTURE_SERVICES[@]}"

PHASE="Pre-deployment Health Checks"

./scripts/deployment/health-check.sh --pre-deploy

PHASE="Save Rollback Images"

./scripts/deployment/save-rollback.sh

ROLLBACK_MANIFEST=$(readlink -f "$STATE_DIR/latest-rollback.tsv")
ROLLBACK_ARMED=true

PHASE="Stop Application Services"

"${COMPOSE[@]}" stop \
    gateway \
    ai-capture \
    worker \
    ai-consumer \
    ai-knowledge-worker \
    ai-traceability-worker \
    ai-service \
    backend \
    react-web \
    flutter-web

PHASE="Database Backup"

./scripts/deployment/prepare-release.sh "$RELEASE_TAG"

PHASE="Database Migration"

MIGRATIONS_BEFORE=$(read_migrations)

if [[ -z "$MIGRATIONS_BEFORE" ]]; then
    echo "ERROR: Migration history could not be verified."
    exit 1
fi

ROLLBACK_SAFE=false

"${COMPOSE[@]}" run --rm --no-deps \
    --pull never migrate

PHASE="AI Setup"

"${COMPOSE[@]}" run --rm --no-deps \
    --pull never ai-setup

MIGRATIONS_AFTER=$(read_migrations)

if [[ "$MIGRATIONS_BEFORE" == "$MIGRATIONS_AFTER" &&
      "${ALLOW_APP_ROLLBACK_AFTER_SETUP:-false}" == "true" ]]; then
    ROLLBACK_SAFE=true
fi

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
rm -f "$STATE_DIR/trace-absent"
if [[ "$CAPTURE_REQUIRED" == 1 ]]; then
    touch "$STATE_DIR/capture-required"
else
    rm -f "$STATE_DIR/capture-required"
fi

PHASE="Save Release State"

printf '%s\n' "$RELEASE_TAG" \
    > "$STATE_DIR/current-release.tmp"

mv "$STATE_DIR/current-release.tmp" \
   "$STATE_DIR/current-release"

ROLLBACK_ARMED=false

echo "===== DEPLOYMENT SUCCESSFUL ====="
echo "Release: $RELEASE_TAG"
