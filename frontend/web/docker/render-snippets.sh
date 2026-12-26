#!/bin/sh
# Renders the shared header snippet with the configured API origins (CSP connect-src).
set -eu
envsubst '${API_CONNECT_SRC} ${LIVEKIT_CONNECT_SRC}' < /etc/nginx/snippets/security-headers.conf.template > /etc/nginx/snippets/security-headers.conf
