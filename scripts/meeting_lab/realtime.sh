#!/usr/bin/env bash
# Start only disposable dependencies on a GitHub-hosted Linux worker.
set -euo pipefail
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted ]]
umask 077
lab="$RUNNER_TEMP/meeting"
mkdir "$lab"
export LAB_REALTIME=1 LAB_INTERNAL="$(openssl rand -hex 32)" LAB_MEDIA_ID="$(openssl rand -hex 18)" LAB_MEDIA_SECRET="$(openssl rand -hex 32)"
export LAB_HOST_PASS="$(openssl rand -hex 32)" LAB_MEMBER_PASS="$(openssl rand -hex 32)"
export MSSQL_SA_PASSWORD="R9!$(openssl rand -hex 24)"
for mask in "$LAB_HOST_PASS" "$LAB_MEMBER_PASS" "$LAB_INTERNAL" "$MSSQL_SA_PASSWORD" "$LAB_MEDIA_SECRET"; do
  echo "::add-mask::$mask"
done
trap 'if [[ $? -ne 0 ]]; then grep -Eo "[A-Za-z]+(Exception|Error)|Error Number:[0-9]+|[Ll]ab exception [a-zA-Z]+" "$lab/host" | tail -12 || true; fi' EXIT
docker run -d --name meeting-sql -p 127.0.0.1:1433:1433 -e ACCEPT_EULA=Y -e MSSQL_SA_PASSWORD \
  -e MSSQL_MEMORY_LIMIT_MB=2200 mcr.microsoft.com/mssql/server:2022-latest >"$lab/sql.log" &
sql=$!
curl -fsSL --max-time 90 -o "$lab/lk.tar.gz" https://github.com/livekit/livekit/releases/download/v1.14.1/livekit_1.14.1_linux_amd64.tar.gz
echo "29343c0fec9fd0ef87e68fd339eb7aae4b8c9c22217db7b5695bb0290f91eb54  $lab/lk.tar.gz" | sha256sum -c -
tar -xzf "$lab/lk.tar.gz" -C "$lab" livekit-server
printf 'keys:\n  "%s": "%s"\nrtc:\n  enable_loopback_candidate: true\n  udp_port: 7882\n  tcp_port: 7881\n' "$LAB_MEDIA_ID" "$LAB_MEDIA_SECRET" >"$lab/rtc.yaml"
"$lab/livekit-server" --config "$lab/rtc.yaml" --bind 127.0.0.1 --node-ip 127.0.0.1 >"$lab/media" 2>&1 &
python3.12 -m venv "$lab/client"
"$lab/client/bin/python" -m pip install -q httpx==0.28.1 websockets==15.0.1
wait "$sql"
for i in {1..70}; do
  if docker logs meeting-sql 2>&1 | grep -q 'ready for client connections'; then break; fi
  sleep 1
done
if [[ "${LAB_CAPTURE_REPLAY:-0}" == 1 ]]; then
  if [[ -z "${LAB_REVIEW:-}" ]]; then
    # Offline replay of the synthetic engineering case. No employee or customer data.
    export LAB_REVIEW
    LAB_REVIEW="$(PYTHONPATH=scripts/meeting_lab python3.12 - <<'PYCODE'
import base64, json
from copilot import clarification
from technical import SPEECH
entry = clarification(". ".join(SPEECH[1]), 1, "Who should receive the inventory reports, and when should they be sent?")
print(base64.b64encode(json.dumps(entry).encode()).decode())
PYCODE
)"
  fi
  (
    set -e
    docker run -d --name meeting-graph -p 127.0.0.1:7687:7687 -e NEO4J_AUTH=none \
      -e NEO4J_server_memory_heap_max__size=512m -e NEO4J_server_memory_heap_initial__size=256m \
      -e NEO4J_server_memory_pagecache_size=128m neo4j:5-community >"$lab/graph.log" &
    graph=$!
    python3.12 -m venv "$lab/analysis"
    source "$lab/analysis/bin/activate"
    python -m pip install -q --only-binary=:all: -r ai-service/requirements.txt
    wait "$graph"
    source scripts/meeting_lab/analysis-env.sh
    export PYTHONPATH="$PWD/ai-service"
    python -m syntrace_ai.workers.setup_constraints >"$lab/schema" 2>&1
    python -m uvicorn syntrace_ai.api.ai_service:app --host 127.0.0.1 --port 18000 --no-access-log >"$lab/ai" 2>&1 &
    curl -fsS --retry 8 --retry-connrefused -o /dev/null http://127.0.0.1:18000/health
  )
fi
dotnet scripts/meeting_lab/Host/bin/Debug/net10.0/Host.dll >"$lab/host" 2>&1 &
host=$!
unset MSSQL_SA_PASSWORD LAB_MEDIA_ID LAB_MEDIA_SECRET
for i in {1..90}; do
  if curl -sf -o /dev/null -H "X-Internal-Api-Key: $LAB_INTERNAL" http://127.0.0.1:18993/fixture/ready; then break; fi
  kill -0 "$host"
  sleep 1
done
curl -fsS -o /dev/null -H "X-Internal-Api-Key: $LAB_INTERNAL" http://127.0.0.1:18993/fixture/ready
LAB_INTERNAL='' "$lab/client/bin/python" -I scripts/meeting_lab/realtime.py
if [[ "${LAB_CAPTURE_REPLAY:-0}" == 1 ]]; then
  "$lab/client/bin/python" -I scripts/meeting_lab/mobile_capture.py >"$lab/replay-capture" 2>&1 &
fi
unset LAB_INTERNAL
python3 - "$lab/device.json" <<'PY'
import json, os, sys
with open(sys.argv[1], "w") as f:
    json.dump({k:os.environ[k] for k in ("LAB_HOST_PASS","LAB_MEMBER_PASS")},f)
PY
