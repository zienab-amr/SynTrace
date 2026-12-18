#!/usr/bin/env bash

set -Eeuo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."

umask 077

STATE_DIR="$HOME/.syntrace-deployment"

mkdir -p "$STATE_DIR"

STAMP=$(date -u +%Y%m%d-%H%M%S)

MANIFEST="$STATE_DIR/rollback-$STAMP.tsv"

printf "Service\tImageId\tRollbackTag\n" > "$MANIFEST"

SERVICES=(
    backend
    worker
    ai-service
    ai-consumer
    ai-knowledge-worker
    ai-traceability-worker
    ai-capture
    react-web
    flutter-web
    gateway
)

echo "===== Saving Current Running Images ====="

for SERVICE in "${SERVICES[@]}"; do

    CONTAINER_ID=$(docker compose \
        --profile ai --profile web --profile capture \
        ps -q "$SERVICE")

    if [[ -z "$CONTAINER_ID" ]]; then
        if [[ "$SERVICE" == "ai-traceability-worker" || "$SERVICE" == "ai-capture" ]]; then
            printf "%s\t%s\t%s\n" "$SERVICE" "ABSENT" "-" >> "$MANIFEST"
            echo "INFO: $SERVICE did not exist before this release; absence recorded for rollback."
            continue
        fi
        echo "ERROR: Container not found for $SERVICE"
        exit 1
    fi

    IMAGE_ID=$(docker inspect "$CONTAINER_ID" --format '{{.Image}}')

    ROLLBACK_TAG="syntrace-rollback-${SERVICE}:${STAMP}"

    if docker image inspect "$IMAGE_ID" >/dev/null 2>&1; then
        docker tag "$IMAGE_ID" "$ROLLBACK_TAG"
        echo "Original image preserved: $SERVICE"
    else
        case "$SERVICE" in
            flutter-web|react-web)
                echo "WARNING: Original image unavailable for $SERVICE"
                echo "Creating fallback container snapshot..."
                docker commit --pause=false "$CONTAINER_ID" "$ROLLBACK_TAG"
                ;;
            *)
                echo "ERROR: Cannot safely preserve $SERVICE"
                exit 1
                ;;
        esac
    fi

    IMAGE_ID=$(docker image inspect "$ROLLBACK_TAG" --format '{{.Id}}')

    printf "%s\t%s\t%s\n" \
        "$SERVICE" "$IMAGE_ID" "$ROLLBACK_TAG" >> "$MANIFEST"

    echo "Saved: $SERVICE -> $ROLLBACK_TAG"

done

ln -sfn "$MANIFEST" "$STATE_DIR/latest-rollback.tsv"

echo "===== Rollback Images Saved Successfully ====="

echo "Manifest: $MANIFEST"
