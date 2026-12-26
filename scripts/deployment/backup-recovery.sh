#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

# Explicit opt-in: the graph dump requires a maintenance window.
[[ "${1:-}" == "--execute" ]] || {
    echo "Dry run: would stop application writers, capture SQL/Neo4j/configuration, resume services, encrypt and upload to S3."
    echo "Requires SYNTRACE_BACKUP_S3_URI and SYNTRACE_BACKUP_AGE_RECIPIENT."
    exit 0
}
: "${SYNTRACE_BACKUP_S3_URI:?Private S3 prefix required}"
: "${SYNTRACE_BACKUP_AGE_RECIPIENT:?Offline age public recipient required}"
[[ "$SYNTRACE_BACKUP_S3_URI" =~ ^s3://[a-z0-9][a-z0-9.-]+/[a-zA-Z0-9/_-]+$ ]]
[[ "$SYNTRACE_BACKUP_AGE_RECIPIENT" =~ ^age1[0-9a-z]+$ ]]
for tool in docker aws age flock tar sha256sum; do command -v "$tool" >/dev/null; done
state="$HOME/.syntrace-deployment"
mkdir -p "$state"
exec 8>"$state/monitor.lock"
flock -n 8 || { echo "Release monitor or backup already running."; exit 1; }
exec 9>"$state/deployment.lock"
flock -n 9 || { echo "Deployment or backup already running."; exit 1; }
[[ ! -e "$state/deployment-blocked" ]] || { echo "Resolve deployment block first."; exit 1; }
release=$(cat "$state/current-release")
[[ "$release" =~ ^[0-9a-f]{40}$ ]]
[[ "$(git rev-parse HEAD)" == "$release" ]] || { echo "Deployed release and checkout differ."; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Working tree not clean."; exit 1; }
available=$(df --output=avail -k "$state" | tail -1)
(( available >= 5 * 1024 * 1024 )) || { echo "Insufficient disk space."; exit 1; }
root="$HOME/.syntrace-backups"
mkdir -p "$root"
chmod 700 "$root"
stamp="$(date -u +%Y%m%dT%H%M%SZ)-${release:0:12}"
stage=$(mktemp -d "$root/.capture-XXXXXX")
sql="syntrace-sqlserver"
graph="syntrace-neo4j-1"
api="syntrace-backend-1"
sqlfile="/var/opt/mssql/data/SynTrace_Recovery_$stamp.bak"
stopped=()
graph_stopped=false
sql_created=false
resume() {
    local failed=0
    if [[ "$graph_stopped" == true ]]; then
        if docker start "$graph" >/dev/null; then
            graph_stopped=false
            for ((i=0; i<60; i++)); do
                [[ "$(docker inspect -f '{{.State.Health.Status}}' "$graph")" == healthy ]] && break
                sleep 3
            done
            [[ "$(docker inspect -f '{{.State.Health.Status}}' "$graph")" == healthy ]] || failed=1
        else
            failed=1
        fi
    fi
    # Resume every container we stopped, even if another service failed.
    local i
    for ((i=${#stopped[@]}-1; i>=0; i--)); do
        docker start "${stopped[i]}" >/dev/null || failed=1
    done
    stopped=()
    return "$failed"
}
cleanup() {
    local code=$?
    trap - EXIT
    set +e
    resume || { echo "CRITICAL: service restart incomplete; check containers." >&2; code=1; }
    if [[ "$sql_created" == true ]]; then
        docker exec -u 0 "$sql" rm -f -- "$sqlfile" || code=1
    fi
    rm -rf -- "$stage"
    exit "$code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

for c in "$sql" "$graph" "$api"; do
    [[ "$(docker inspect -f '{{.State.Running}}' "$c")" == true ]]
done
# Preflight cloud access and public encryption key before interrupting services.
printf 'SynTrace backup probe\n' | age -r "$SYNTRACE_BACKUP_AGE_RECIPIENT" > "$stage/probe.age"
prefix="${SYNTRACE_BACKUP_S3_URI%/}/$stamp"
aws s3 cp "$stage/probe.age" "$prefix/preflight.age" --sse AES256 --only-show-errors
rm "$stage/probe.age"
graph_image=$(docker inspect -f '{{.Image}}' "$graph")
graph_user=$(docker exec "$graph" id -u neo4j):$(docker exec "$graph" id -g neo4j)
sql_image=$(docker inspect -f '{{.Image}}' "$sql")
docker image inspect "$graph_image" --format '{{json .RepoDigests}}' > "$stage/neo4j-image.json"
docker image inspect "$sql_image" --format '{{json .RepoDigests}}' > "$stage/sql-image.json"
printf '%s\n' "$release" > "$stage/release.txt"
printf '%s\n' "$(date -u +%FT%TZ)" > "$stage/capture-start.txt"

# Stop ingress first, then known application writers. Database services stay
# running until the SQL backup and graph counts have been captured.
optional_writers=()
for writer in syntrace-ai-capture-1 syntrace-ai-traceability-worker-1; do
    if docker inspect "$writer" >/dev/null 2>&1; then optional_writers+=("$writer"); fi
done
for c in syntrace-gateway-1 "${optional_writers[@]}" syntrace-react-web-1 syntrace-flutter-web-1 syntrace-worker-1 syntrace-ai-consumer-1 syntrace-ai-knowledge-worker-1 syntrace-ai-service-1 "$api"; do
    if [[ "$(docker inspect -f '{{.State.Running}}' "$c")" == true ]]; then
        stopped+=("$c")
        docker stop -t 60 "$c" >/dev/null
    fi
done
sql_created=true
docker exec "$sql" sh -c '
    export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
    /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -Q "
        BACKUP DATABASE [SynTraceDB] TO DISK = N'\''$1'\'' WITH COPY_ONLY, INIT, CHECKSUM, COMPRESSION;
        RESTORE VERIFYONLY FROM DISK = N'\''$1'\'' WITH CHECKSUM;"
' sh "$sqlfile"
docker exec -u 0 "$sql" cat "$sqlfile" > "$stage/SynTraceDB.bak"
docker exec -u 0 "$sql" rm -f -- "$sqlfile"
sql_created=false
docker exec "$sql" sh -c '
    export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
    /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -d SynTraceDB -h -1 -W -Q "SET NOCOUNT ON; SELECT COUNT_BIG(*) FROM dbo.__EFMigrationsHistory;"
' > "$stage/sql-migration-count.txt"
docker exec "$graph" sh -c 'cypher-shell -u neo4j -p "${NEO4J_AUTH#neo4j/}" -d neo4j --format plain "MATCH (n) RETURN count(n) AS nodes; MATCH ()-[r]->() RETURN count(r) AS relationships;"' > "$stage/neo4j-counts.txt"

# The stopped backend container's mounted key ring remains available via
# docker cp. Never print .env or credential contents.
cp .env "$stage/deployment.env"
mkdir "$stage/dataprotection"
docker cp "$api:/root/.aspnet/DataProtection-Keys/." "$stage/dataprotection/"
docker cp "$api:/run/secrets/github-app.pem" "$stage/github-app.pem"
if grep -q '^SYNTRACE_FCM_ENABLED=true$' .env; then
    docker cp "$api:/run/secrets/firebase-service-account.json" "$stage/firebase-service-account.json"
fi
# Neo4j Community requires an offline dump. Use the exact running image and
# its data volume, no network, no new database server.
graph_stopped=true
docker stop -t 60 "$graph" >/dev/null
for database in neo4j system; do
    docker run --rm --network none --volumes-from "$graph" --user "$graph_user" \
        --entrypoint /var/lib/neo4j/bin/neo4j-admin "$graph_image" database dump "$database" --to-stdout > "$stage/$database.dump"
    test -s "$stage/$database.dump"
done
printf '%s\n' "$(date -u +%FT%TZ)" > "$stage/capture-end.txt"
resume
echo "Application containers resumed; checking health."
bash scripts/deployment/health-check.sh --pre-deploy

# Private staging directory, encrypted off-host copy. No private decryption
# key is required or stored on the production host.
chmod -R go-rwx "$stage"
(cd "$stage"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
archive="$root/$stamp.tar.gz.age"
tar -C "$stage" -czf - . | age -r "$SYNTRACE_BACKUP_AGE_RECIPIENT" -o "$archive"
(cd "$root"; sha256sum "$(basename "$archive")" > "$(basename "$archive").sha256")
aws s3 cp "$archive" "$prefix/$(basename "$archive")" --sse AES256 --only-show-errors
aws s3 cp "$archive.sha256" "$prefix/$(basename "$archive").sha256" --sse AES256 --only-show-errors
# A completion marker is uploaded only after both objects succeed.
printf '%s\n' "$stamp" > "$stage/complete"
aws s3 cp "$stage/complete" "$prefix/COMPLETE" --sse AES256 --only-show-errors
touch "$archive.uploaded"
printf '%s\n' "$stamp" > "$root/latest-success.tmp"
mv "$root/latest-success.tmp" "$root/latest-success"
# Delete only expired local encrypted archives whose upload completed.
while IFS= read -r -d '' marker; do
    old="${marker%.uploaded}"
    rm -f -- "$old" "$old.sha256" "$marker"
done < <(find "$root" -maxdepth 1 -type f -name '*.tar.gz.age.uploaded' -mtime +7 -print0)
echo "Encrypted off-host backup completed: $stamp"
