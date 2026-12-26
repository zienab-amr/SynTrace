#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
# Run on an isolated recovery host, NOT the production EC2 instance.
[[ "${1:-}" == "--isolated-restore" && $# == 2 ]] || {
    echo "Usage: restore-check.sh --isolated-restore /path/to/decrypted-backup-directory"
    exit 2
}
dir=$(realpath "$2")
[[ -d "$dir" ]]
if docker ps -a --format '{{.Names}}' | grep -Eq '^syntrace-(backend-1|sqlserver|neo4j-1)$'; then
    echo "Refusing to run on a host containing SynTrace application containers."
    exit 1
fi
(cd "$dir"; sha256sum --strict -c SHA256SUMS)
for f in SynTraceDB.bak neo4j.dump system.dump sql-image.json neo4j-image.json; do test -s "$dir/$f"; done
read_image() {
    python3 - "$1" <<'PY'
import json, re, sys
values = json.load(open(sys.argv[1]))
for value in values or []:
    if re.fullmatch(r"[A-Za-z0-9./:_-]+@sha256:[a-f0-9]{64}", value):
        print(value)
        break
else:
    raise SystemExit("Missing immutable image digest")
PY
}
sqlimage=$(read_image "$dir/sql-image.json")
graphimage=$(read_image "$dir/neo4j-image.json")
docker pull "$sqlimage"
docker pull "$graphimage"
suffix=$(date +%s)-$$
sql="recovery-sql-$suffix"
graph="recovery-graph-$suffix"
sqlvol="recovery-sql-data-$suffix"
graphvol="recovery-graph-data-$suffix"
envfile=$(mktemp)
cleanup() {
    local code=$?
    trap - EXIT
    set +e
    docker rm -f "$sql" "$graph" >/dev/null 2>&1
    docker volume rm "$sqlvol" "$graphvol" >/dev/null 2>&1
    rm -f "$envfile"
    exit "$code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
password="R3covery!$(openssl rand -hex 20)"
printf 'ACCEPT_EULA=Y\nMSSQL_SA_PASSWORD=%s\n' "$password" > "$envfile"
unset password
docker volume create "$sqlvol" >/dev/null
docker volume create "$graphvol" >/dev/null
docker run -d --name "$sql" --network none --env-file "$envfile" -v "$sqlvol:/var/opt/mssql" "$sqlimage" >/dev/null
sqlcmd() {
    docker exec "$sql" sh -c 'export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"; exec /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b "$@"' sh "$@"
}
for ((i=0; i<60; i++)); do
    sqlcmd -Q 'SELECT 1' >/dev/null 2>&1 && break
    sleep 3
done
sqlcmd -Q 'SELECT 1' >/dev/null
docker cp "$dir/SynTraceDB.bak" "$sql:/tmp/restore.bak"
docker exec -u 0 "$sql" chmod 644 /tmp/restore.bak
# Same SQL image and standard data paths; no existing SynTraceDB in this
# isolated fresh volume. No REPLACE or production database access.
sqlcmd -Q "RESTORE DATABASE [SynTraceDB] FROM DISK=N'/tmp/restore.bak' WITH CHECKSUM, RECOVERY;"
sqlcmd -d SynTraceDB -Q 'DBCC CHECKDB ([SynTraceDB]) WITH NO_INFOMSGS, ALL_ERRORMSGS;'
actual=$(sqlcmd -d SynTraceDB -h -1 -W -Q 'SET NOCOUNT ON; SELECT COUNT_BIG(*) FROM dbo.__EFMigrationsHistory;' | tr -d '[:space:]')
expected=$(tr -d '[:space:]' < "$dir/sql-migration-count.txt")
[[ "$actual" =~ ^[0-9]+$ && "$actual" == "$expected" ]]
echo "SQL restore and migration count passed."

# Load graph archives into an entirely new Docker volume, never production.
# The helper uses stdin so decrypted backup permissions need not be widened.
for db in system neo4j; do
    docker run --rm -i --network none -v "$graphvol:/data" \
        --entrypoint /var/lib/neo4j/bin/neo4j-admin "$graphimage" database load "$db" --from-stdin --overwrite-destination=true < "$dir/$db.dump"
done
# No network or published ports. Auth disabled ONLY for this disposable check.
docker run -d --name "$graph" --network none -e NEO4J_AUTH=none -v "$graphvol:/data" "$graphimage" >/dev/null
graph_query() {
    docker exec "$graph" cypher-shell -d neo4j --format plain 'MATCH (n) RETURN count(n) AS nodes; MATCH ()-[r]->() RETURN count(r) AS relationships;'
}
for ((i=0; i<60; i++)); do
    graph_query >/dev/null 2>&1 && break
    sleep 3
done
graph_query > "$envfile"
diff -u "$dir/neo4j-counts.txt" "$envfile"
echo "Neo4j restore and graph counts passed."
echo "Isolated database checks passed; application integration and key recovery must still be tested separately."
