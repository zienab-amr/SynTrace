#!/usr/bin/env bash

set -Eeuo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."

export RELEASE_TAG="${1:?Usage: prepare-release.sh COMMIT_SHA}"

if [[ ! "$RELEASE_TAG" =~ ^[0-9a-f]{40}$ ]]; then
    echo "ERROR: Release tag must be a full Git commit SHA."
    exit 1
fi

COMPOSE=(
    docker compose
    -f docker-compose.yml
    -f docker-compose.prod.yml
    --profile ai
    --profile web
)

echo "===== Preparing Release: $RELEASE_TAG ====="

echo "===== Validating Compose Configuration ====="

"${COMPOSE[@]}" config --quiet

echo "===== Checking Available Disk Space ====="

AVAILABLE_KB=$(df --output=avail -k . | tail -1 | tr -d ' ')

if (( AVAILABLE_KB < 5 * 1024 * 1024 )); then
    echo "ERROR: Less than 5 GB of free disk space."
    exit 1
fi

echo "===== Pulling Release Images ====="

"${COMPOSE[@]}" pull \
    backend \
    worker \
    migrate \
    ai-service \
    react-web \
    flutter-web

echo "===== Creating Database Backup ====="

BACKUP_NAME="SynTraceDB_PreDeploy_${RELEASE_TAG:0:12}_$(date -u +%Y%m%d_%H%M%S).bak"

"${COMPOSE[@]}" exec -T sqlserver sh -c '
export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"

/opt/mssql-tools18/bin/sqlcmd \
    -S localhost \
    -U sa \
    -C \
    -b \
    -Q "
BACKUP DATABASE [SynTraceDB]
TO DISK = N'\''/var/opt/mssql/$1'\''
WITH COPY_ONLY, INIT, CHECKSUM;

RESTORE VERIFYONLY
FROM DISK = N'\''/var/opt/mssql/$1'\''
WITH CHECKSUM;
"
' sh "$BACKUP_NAME"

echo "===== Release Preparation Successful ====="
echo "Release: $RELEASE_TAG"
echo "Database backup: $BACKUP_NAME"
