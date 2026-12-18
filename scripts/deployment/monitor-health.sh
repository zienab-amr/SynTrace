#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
state="$HOME/.syntrace-deployment"
mkdir -p "$state"
exec 8>"$state/monitor.lock"
flock -n 8 || { echo "Health check skipped: deployment or maintenance active."; exit 0; }
exec 9>"$state/deployment.lock"
flock -n 9 || { echo "Health check skipped: deployment or maintenance active."; exit 0; }
issues=()
add() { issues+=("$1"); }
if [[ -f "$state/capture-required" ]]; then
    capture_status=$(docker inspect -f '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{end}}' syntrace-ai-capture-1 2>/dev/null || true)
    [[ "$capture_status" == running/healthy ]] || add "container:syntrace-ai-capture-1"
fi
for service in syntrace-ai-traceability-worker-1 syntrace-backend-1 syntrace-worker-1 syntrace-ai-service-1 syntrace-ai-consumer-1 syntrace-ai-knowledge-worker-1 syntrace-react-web-1 syntrace-flutter-web-1 syntrace-gateway-1 syntrace-sqlserver syntrace-rabbitmq syntrace-neo4j-1 syntrace-ollama-1; do
    if [[ "$service" == syntrace-ai-traceability-worker-1 && -f "$state/trace-absent" ]]; then continue; fi
    status=$(docker inspect -f '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$service" 2>/dev/null || true)
    [[ "$status" == running/healthy || "$status" == running/none ]] || add "container:$service"
done
for url in http://127.0.0.1:8081/health/ready http://127.0.0.1:8082/health/ready http://127.0.0.1:8000/health; do
    curl -fsS --max-time 8 "$url" >/dev/null 2>&1 || add "readiness:$url"
done
for path in /api/internal/meetings/active /openapi/v1.json /scalar /health/rbac /health/push; do
    code=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:8082$path" || true)
    [[ "$code" == 404 ]] || add "gateway-isolation:$path"
done
disk=$(df --output=pcent / | tail -1 | tr -dc '0-9')
free=$(df --output=avail -k / | tail -1)
(( disk < 85 && free >= 5*1024*1024 )) || add "disk-pressure"
memory=$(awk '/MemAvailable:/{print $2}' /proc/meminfo)
(( memory >= 512*1024 )) || add "memory-pressure"
[[ ! -e "$state/deployment-blocked" ]] || add "deployment-blocked"
systemctl is-active --quiet syntrace-deploy.timer || add "deploy-timer-inactive"
if [[ "${SYNTRACE_EXPECT_DAILY_BACKUP:-false}" == true ]]; then
    marker="$HOME/.syntrace-backups/latest-success"
    if [[ ! -f "$marker" ]] || (( $(date +%s) - $(stat -c %Y "$marker") > 30*3600 )); then
        add "backup-stale-or-missing"
    fi
fi
if (( ${#issues[@]} == 0 )); then
    status="OK"
else
    status=$(printf '%s\n' "${issues[@]}" | sort -u)
fi
previous=$(cat "$state/health-last-status" 2>/dev/null || true)
printf '%s\n' "$status"
# Optional SNS: publish on state change only, no logs or credentials.
# Failed delivery leaves the previous marker unchanged so it is retried.
if [[ "$status" != "$previous" ]]; then
    if [[ -n "${SYNTRACE_MONITOR_SNS_TOPIC_ARN:-}" ]]; then
        aws sns publish --topic-arn "$SYNTRACE_MONITOR_SNS_TOPIC_ARN" --subject "SynTrace staging health" --message "$status" >/dev/null
    fi
    printf '%s\n' "$status" > "$state/health-last-status.tmp"
    mv "$state/health-last-status.tmp" "$state/health-last-status"
fi
[[ "$status" == OK ]]
