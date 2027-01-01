#!/usr/bin/env bash
# Fresh GitHub-hosted Ubuntu runner only. No deployment configuration.
set -euo pipefail
umask 077
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted ]]
lab="$RUNNER_TEMP/meeting"
mkdir "$lab"
diagnostics() {
  for file in build host schema ai media pull.log ollama.log graph.log sql.log; do
    if [[ -s "$lab/$file" ]]; then
      echo "LAB diagnostic $file"
      grep -Eo 'error (CS|NETSDK|MSB|NU)[0-9]+|[[:alpha:]]+(Error|Exception)|Error Number:[0-9]+|HTTP [45][0-9][0-9]|[0-9]+ (Not Found|Unauthorized|Forbidden|Bad Request)' "$lab/$file" | sort -u | head -10 || true
    fi
  done
}
trap 'rc=$?; if [[ $rc -ne 0 ]]; then diagnostics; fi' EXIT
export LAB_INTERNAL="$(openssl rand -hex 32)" LAB_MEDIA_ID="$(openssl rand -hex 18)" LAB_MEDIA_SECRET="$(openssl rand -hex 32)"
export MSSQL_SA_PASSWORD="R9!$(openssl rand -hex 24)"
printf '%s' "$LAB_INTERNAL" >"$lab/internal"
docker run -d --name meeting-sql -p 127.0.0.1:1433:1433 -e ACCEPT_EULA=Y -e MSSQL_SA_PASSWORD \
  -e MSSQL_MEMORY_LIMIT_MB=2200 mcr.microsoft.com/mssql/server:2022-latest >"$lab/sql.log" 2>&1 &
sql=$!
docker run -d --name meeting-graph -p 127.0.0.1:7687:7687 -e NEO4J_AUTH=none \
  -e NEO4J_server_memory_heap_max__size=512m -e NEO4J_server_memory_heap_initial__size=256m \
  -e NEO4J_server_memory_pagecache_size=128m neo4j:5-community >"$lab/graph.log" 2>&1 &
graph=$!
(
  curl -fsSL --max-time 280 -o "$lab/runtime.zst" https://github.com/ollama/ollama/releases/download/v0.40.26/ollama-linux-amd64.tar.zst
  cd "$lab"
  echo "af4d3fd9162092b20626fcf1c28903d45fffe4b32a58a10343121467122a802d  runtime.zst" | sha256sum -c -
  tar --zstd -xf runtime.zst --exclude='*cuda*' --exclude='*rocm*' --exclude='*vulkan*'
  export OLLAMA_HOST=127.0.0.1:11434 OLLAMA_MODELS="$lab/models" OLLAMA_NO_CLOUD=1 OLLAMA_NUM_PARALLEL=1
  bin/ollama serve >ollama.log 2>&1 &
  sleep 4
  bin/ollama pull qwen3:4b-instruct >pull.log 2>&1
  bin/ollama pull nomic-embed-text >>pull.log 2>&1
  test -f models/blobs/sha256-85e4a5b7b8ef0e48af0e8658f5aaab9c2324c76c1641493f4d1e25fce54b18b9
  test -f models/blobs/sha256-970aa74c0a90ef7482477cf803618e776e173c007bf957f635f1015bfcfef0e6
) &
models=$!
echo "LAB prepare audio"
python3.12 -m venv "$lab/voice"
(
  source "$lab/voice/bin/activate"
  python -m pip install -q --only-binary=:all: --require-hashes -r scripts/stt_lab/requirements.txt
  if [[ ${1:-} != copilot* ]]; then python -I scripts/stt_lab/samples.py "$lab"; fi
  python -m pip install -q piper-tts==1.3.0
  for suffix in .onnx .onnx.json; do
    curl -fsSL --max-time 100 -o "$lab/lessac$suffix" "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium$suffix"
  done
  echo "5efe09e69902187827af646e1a6e9d269dee769f9877d17b16b1b46eeaaf019f  $lab/lessac.onnx" | sha256sum -c -
  echo "efe19c417bed055f2d69908248c6ba650fa135bc868b0e6abb3da181dab690a0  $lab/lessac.onnx.json" | sha256sum -c -
  ln -s "$(python -c 'import imageio_ffmpeg as f;print(f.get_ffmpeg_exe())')" "$lab/voice/bin/ffmpeg"
  if [[ ${1:-} == copilot-mixed* ]]; then
    if [[ "$1" == copilot-mixed-engineering ]]; then
      python -I scripts/meeting_lab/mixed.py "$lab" engineering
    else
      python -I scripts/meeting_lab/mixed.py "$lab"
    fi
  elif [[ ${1:-} == copilot* ]]; then
    python -I scripts/meeting_lab/copilot.py "$lab" voices
  else
    bash scripts/meeting_lab/voice.sh "$lab"
  fi
)
echo "LAB prepare dependencies"
python3.12 -m venv "$lab/client"
"$lab/client/bin/python" -I -m pip install -q --only-binary=:all: -r ai-service/requirements-capture.txt httpx==0.28.1 websockets==15.0.1
if [[ ${1:-} == copilot* ]]; then
  "$lab/client/bin/python" -I -m pip install -q --only-binary=:all: 'neo4j>=5.20,<6'
  if [[ $1 == copilot || $1 == copilot-mixed-local ]]; then
    model=small.en
    if [[ $1 == copilot-mixed-local ]]; then model=large-v3-turbo; fi
    "$lab/client/bin/python" -I -m pip install -q --only-binary=:all: -r ai-service/requirements-whisper.txt
    HF_HUB_DISABLE_XET=1 "$lab/client/bin/python" -I -c 'import sys; from faster_whisper.utils import download_model; download_model(sys.argv[2], output_dir=sys.argv[1])' "$lab/whisper" "$model"
  fi
fi
python3.12 -m venv "$lab/analysis"
source "$lab/analysis/bin/activate"
python -m pip install -q --only-binary=:all: -r ai-service/requirements.txt
curl -fsSL --max-time 90 -o "$lab/lk.tar.gz" https://github.com/livekit/livekit/releases/download/v1.14.1/livekit_1.14.1_linux_amd64.tar.gz
echo "29343c0fec9fd0ef87e68fd339eb7aae4b8c9c22217db7b5695bb0290f91eb54  $lab/lk.tar.gz" | sha256sum -c -
tar -xzf "$lab/lk.tar.gz" -C "$lab" livekit-server
printf 'keys:\n  "%s": "%s"\nrtc:\n  enable_loopback_candidate: true\n  udp_port: 7882\n  tcp_port: 7881\n' "$LAB_MEDIA_ID" "$LAB_MEDIA_SECRET" >"$lab/rtc.yaml"
"$lab/livekit-server" --config "$lab/rtc.yaml" --bind 127.0.0.1 --node-ip 127.0.0.1 >"$lab/media" 2>&1 &
echo "LAB prepare sql"
wait "$sql"
if [[ "${1:-}" == copilot-mixed-engineering ]]; then
  export LAB_REALTIME=1 LAB_HOST_PASS="$(openssl rand -hex 32)" LAB_MEMBER_PASS="$(openssl rand -hex 32)"
  printf '%s' "$LAB_HOST_PASS" >"$lab/host-pass"
fi
dotnet scripts/meeting_lab/Host/bin/Debug/net10.0/Host.dll >"$lab/host" 2>&1 &
host=$!
unset MSSQL_SA_PASSWORD LAB_MEDIA_ID LAB_MEDIA_SECRET LAB_HOST_PASS LAB_MEMBER_PASS
echo "LAB prepare graph"
wait "$graph"
source scripts/meeting_lab/analysis-env.sh
export PYTHONPATH="$PWD/ai-service"
python -m syntrace_ai.workers.setup_constraints >"$lab/schema" 2>&1
python -m uvicorn syntrace_ai.api.ai_service:app --host 127.0.0.1 --port 18000 --no-access-log >"$lab/ai" 2>&1 &
echo "LAB prepare host"
for i in {1..100}; do
  if curl -sf -o /dev/null -H "X-Internal-Api-Key: $LAB_INTERNAL" http://127.0.0.1:18993/fixture/ready; then break; fi
  kill -0 "$host"
  sleep 1
done
curl -fsS -o /dev/null -H "X-Internal-Api-Key: $LAB_INTERNAL" http://127.0.0.1:18993/fixture/ready
curl -fsS -o /dev/null http://127.0.0.1:7880/
curl -fsS --retry 8 --retry-connrefused -o /dev/null http://127.0.0.1:18000/health
echo "LAB prepare models"
wait "$models"
curl -fsS -o /dev/null --max-time 100 -d '{"model":"qwen3:4b-instruct","messages":[{"role":"user","content":"Say OK"}],"stream":false,"options":{"num_predict":4,"num_ctx":8192}}' http://127.0.0.1:11434/api/chat
curl -fsS -o /dev/null --max-time 60 -d '{"model":"nomic-embed-text","input":["test"]}' http://127.0.0.1:11434/api/embed
if [[ ${1:-} == copilot* ]]; then python scripts/meeting_lab/warm.py; fi
echo "LAB ready"
