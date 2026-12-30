#!/usr/bin/env bash
set -euo pipefail
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted ]]
umask 077
lab="$RUNNER_TEMP/meeting"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$lab/key.pem" -out "$lab/cert.pem" -subj '/CN=127.0.0.1' -addext 'subjectAltName=IP:127.0.0.1' -days 1 >/dev/null 2>&1
base="$PWD/scripts/meeting_lab/react"
cd frontend/web
export CHROME_BIN="$(command -v google-chrome)"
npm ci --no-audit --no-fund
npm install --no-save --ignore-scripts --no-audit --no-fund --package-lock=false playwright-core@1.55.0
cp "$base"/{app.jsx,browser.mjs,review.mjs} ./
printf '%s\n' '<!doctype html><html><body><div id="lab"></div><script type="module" src="/app.jsx"></script></body></html>' >meeting-lab.html
node browser.mjs
