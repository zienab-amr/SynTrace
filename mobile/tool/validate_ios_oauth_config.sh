#!/bin/bash
set -eu
dart_host=''
count=0
IFS=',' read -ra defines <<< "${DART_DEFINES:-}"
for define in "${defines[@]:-}"; do
    [ -n "$define" ] || continue
    decoded="$(printf '%s' "$define" | base64 -D 2>/dev/null || printf '%s' "$define" | base64 -d)"
    case "$decoded" in
        OAUTH_APP_LINK_HOST=*)
            dart_host="${decoded#OAUTH_APP_LINK_HOST=}"
            count=$((count + 1))
            ;;
    esac
done
native_host="${SYNTRACE_OAUTH_APP_LINK_HOST:-}"
if [ "$count" -gt 1 ] || [ "$dart_host" != "$native_host" ]; then
    echo "error: iOS OAuth host must match OAUTH_APP_LINK_HOST in both build configurations." >&2
    exit 1
fi
if [ -n "$native_host" ]; then
    if [[ ! "$native_host" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || \
       [ "${#native_host}" -gt 253 ] || [[ "$native_host" == *.invalid ]] || \
       [ "${CODE_SIGN_ENTITLEMENTS:-}" != Runner/OAuth.entitlements ]; then
        echo "error: Configure a valid iOS OAuth host and Runner/OAuth.entitlements." >&2
        exit 1
    fi
elif [ "${CODE_SIGN_ENTITLEMENTS:-}" = Runner/OAuth.entitlements ]; then
    echo "error: Remove OAuth entitlements until an OAuth host is configured." >&2
    exit 1
fi
