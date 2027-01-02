#!/bin/sh
# Render exact API and media origins; never enable every wss/https destination.
set -eu
# This is the PUBLIC LiveKit URL, not its API key, secret or participant token.
# A Compose env value can be reused safely without maintaining two host lists.
if [ -n "${LIVEKIT_MEDIA_URL:-}" ]; then
  case "$LIVEKIT_MEDIA_URL" in
    wss://*) ;;
    *) echo 'LIVEKIT_MEDIA_URL must be a secure WebSocket URL.' >&2; exit 1 ;;
  esac
  case "$LIVEKIT_MEDIA_URL" in
    *\?*|*\#*) echo 'LIVEKIT_MEDIA_URL must not include a query or fragment.' >&2; exit 1 ;;
  esac
  authority=${LIVEKIT_MEDIA_URL#wss://}
  authority=${authority%%/*}
  if ! printf '%s\n' "$authority" | grep -Eq '^(\[[0-9A-Fa-f:]+\]|[A-Za-z0-9.-]+)(:[0-9]{1,5})?$'; then
    echo 'Invalid LiveKit host. Supply the public media URL without credentials.' >&2
    exit 1
  fi
  LIVEKIT_CONNECT_SRC="${LIVEKIT_CONNECT_SRC:-} wss://$authority https://$authority"
fi
# Allow approved extra exact regional LiveKit origins, not broad scheme wildcards.
for origin in ${LIVEKIT_CONNECT_SRC:-}; do
  if ! printf '%s\n' "$origin" | grep -Eq '^(wss|https)://(\[[0-9A-Fa-f:]+\]|[A-Za-z0-9.-]+)(:[0-9]{1,5})?$'; then
    echo 'LIVEKIT_CONNECT_SRC must contain exact HTTPS/WSS origins separated by spaces.' >&2
    exit 1
  fi
done
export LIVEKIT_CONNECT_SRC
envsubst '${API_CONNECT_SRC} ${LIVEKIT_CONNECT_SRC}' < /etc/nginx/snippets/security-headers.conf.template > /etc/nginx/snippets/security-headers.conf
