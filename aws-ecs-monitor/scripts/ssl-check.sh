#!/usr/bin/env bash
# ssl-check.sh — SSL/TLS certificate expiry check
#
# Usage:
#   scripts/ssl-check.sh --json <host> [--port <p>]
#   scripts/ssl-check.sh <host> [--port <p>]
#
# Exit codes:
#   0  — certificate valid and not expiring soon (>30 days)
#   1  — certificate expiring within 30 days, expired, or unreachable
#   2  — script error (missing host argument)
#   3  — missing required dependency (openssl)

set -euo pipefail

# ---------------------------------------------------------------------------
# Dependency check
# ---------------------------------------------------------------------------
if ! command -v openssl >/dev/null 2>&1; then
  echo "ssl-check.sh: missing required tool: openssl" >&2
  exit 3
fi

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
JSON_MODE=false
HOST=""
PORT=443
WARN_DAYS=30

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)      JSON_MODE=true; shift ;;
    --port)      PORT="${2:?--port requires a value}"; shift 2 ;;
    --port=*)    PORT="${1#--port=}"; shift ;;
    --warn-days) WARN_DAYS="${2:?--warn-days requires a value}"; shift 2 ;;
    --help|-h)
      echo "Usage: $0 [--json] <host> [--port <p>] [--warn-days <d>]" >&2
      exit 0 ;;
    -*)          echo "ssl-check.sh: unknown option: $1" >&2; exit 2 ;;
    *)           HOST="$1"; shift ;;
  esac
done

if [[ -z "$HOST" ]]; then
  echo "ssl-check.sh: host is required" >&2
  exit 2
fi

NOW_ISO=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

# ---------------------------------------------------------------------------
# Retrieve certificate expiry date
# ---------------------------------------------------------------------------
_cert_info=$(echo "" | openssl s_client -connect "${HOST}:${PORT}" -servername "$HOST" 2>/dev/null \
  | openssl x509 -noout -dates 2>/dev/null) || _cert_info=""

if [[ -z "$_cert_info" ]]; then
  if $JSON_MODE; then
    python3 -c "
import json
print(json.dumps({
    'host':          '$HOST',
    'port':          $PORT,
    'ok':            False,
    'days_to_expiry': None,
    'expiry_date':   None,
    'checked_at':    '$NOW_ISO',
    'error':         'Could not retrieve certificate',
}))"
  else
    echo "🔴 $HOST:$PORT — could not retrieve certificate"
  fi
  exit 1
fi

_not_after=$(echo "$_cert_info" | grep "^notAfter=" | sed 's/notAfter=//')
if [[ -z "$_not_after" ]]; then
  if $JSON_MODE; then
    python3 -c "
import json
print(json.dumps({'host':'$HOST','port':$PORT,'ok':False,'days_to_expiry':None,'expiry_date':None,'checked_at':'$NOW_ISO','error':'Could not parse notAfter from cert'}))"
  else
    echo "🔴 $HOST:$PORT — could not parse certificate expiry"
  fi
  exit 1
fi

# ---------------------------------------------------------------------------
# Compute days to expiry (portable: no GNU date required)
# ---------------------------------------------------------------------------
_days=$(python3 -c "
from datetime import datetime, timezone
import sys, subprocess, re

not_after_raw = '''$_not_after'''

# openssl date format: 'Apr  8 12:34:56 2026 GMT'
try:
    expiry = datetime.strptime(not_after_raw.strip(), '%b %d %H:%M:%S %Y %Z')
    expiry = expiry.replace(tzinfo=timezone.utc)
    now    = datetime.now(timezone.utc)
    delta  = (expiry - now).days
    print(delta)
except Exception as e:
    print(-1)
" 2>/dev/null)

DAYS_TO_EXPIRY="${_days:-0}"

if [[ "$DAYS_TO_EXPIRY" -lt 0 ]]; then
  CERT_OK=false; STATUS_TEXT="expired"
elif [[ "$DAYS_TO_EXPIRY" -lt "$WARN_DAYS" ]]; then
  CERT_OK=false; STATUS_TEXT="expiring_soon"
else
  CERT_OK=true; STATUS_TEXT="ok"
fi

if $JSON_MODE; then
  python3 -c "
import json
print(json.dumps({
    'host':           '$HOST',
    'port':           $PORT,
    'ok':             $( $CERT_OK && echo 'True' || echo 'False' ),
    'days_to_expiry': $DAYS_TO_EXPIRY,
    'expiry_date':    '$_not_after',
    'status':         '$STATUS_TEXT',
    'checked_at':     '$NOW_ISO',
}, indent=2))"
else
  _icon="✅"
  $CERT_OK || _icon="🔴"
  echo "$_icon $HOST:$PORT — cert ${STATUS_TEXT} (${DAYS_TO_EXPIRY}d until expiry)"
fi

$CERT_OK && exit 0 || exit 1
