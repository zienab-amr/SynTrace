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
entitlements="${CODE_SIGN_ENTITLEMENTS:-}"
case "$entitlements" in
    Runner/Push.entitlements|Runner/OAuthPush.entitlements)
        case "${SYNTRACE_APS_ENVIRONMENT:-}" in
            development|production) ;;
            *) echo "error: Set SYNTRACE_APS_ENVIRONMENT to development or production." >&2; exit 1 ;;
        esac
        ;;
    *)
        if [ -n "${SYNTRACE_APS_ENVIRONMENT:-}" ]; then
            echo "error: Select the Push or OAuthPush entitlements for iOS push." >&2
            exit 1
        fi
        ;;
esac
if [ -n "$native_host" ]; then
    if [[ ! "$native_host" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || \
       [ "${#native_host}" -gt 253 ] || [[ "$native_host" == *.invalid ]] || \
       [[ "$entitlements" != Runner/OAuth.entitlements && "$entitlements" != Runner/OAuthPush.entitlements ]]; then
        echo "error: Configure a valid iOS OAuth host and Runner/OAuth.entitlements or Runner/OAuthPush.entitlements." >&2
        exit 1
    fi
elif [[ "$entitlements" == Runner/OAuth.entitlements || "$entitlements" == Runner/OAuthPush.entitlements ]]; then
    echo "error: Remove OAuth entitlements until an OAuth host is configured." >&2
    exit 1
fi
