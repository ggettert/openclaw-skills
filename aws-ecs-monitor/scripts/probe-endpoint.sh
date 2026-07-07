#!/usr/bin/env bash
# probe-endpoint.sh — HTTP liveness probe with response-time measurement
#
# Usage:
#   scripts/probe-endpoint.sh --json <url>
#   scripts/probe-endpoint.sh <url>
#
# Exit codes:
#   0  — endpoint reachable and returned a non-error HTTP status
#   1  — endpoint unreachable, timed out, or returned 5xx
#   2  — script error (missing URL argument)
#   3  — missing required dependency (curl)

set -euo pipefail

# ---------------------------------------------------------------------------
# Dependency check
# ---------------------------------------------------------------------------
if ! command -v curl >/dev/null 2>&1; then
  echo "probe-endpoint.sh: missing required tool: curl" >&2
  exit 3
fi

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
JSON_MODE=false
URL=""
TIMEOUT=10

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)      JSON_MODE=true; shift ;;
    --timeout)   TIMEOUT="${2:?--timeout requires a value}"; shift 2 ;;
    --timeout=*) TIMEOUT="${1#--timeout=}"; shift ;;
    --help|-h)
      echo "Usage: $0 [--json] <url> [--timeout <seconds>]" >&2
      exit 0 ;;
    -*)          echo "probe-endpoint.sh: unknown option: $1" >&2; exit 2 ;;
    *)           URL="$1"; shift ;;
  esac
done

if [[ -z "$URL" ]]; then
  echo "probe-endpoint.sh: URL is required" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Probe
# ---------------------------------------------------------------------------
NOW_ISO=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

# Run curl once; capture http_code and time_total in one pass
_curl_out=$(curl -s -o /dev/null \
  -w "%{http_code}|%{time_total}" \
  --max-time "$TIMEOUT" \
  "$URL" 2>/dev/null) || _curl_out="000|0"

HTTP_STATUS="${_curl_out%%|*}"
RESPONSE_TIME_RAW="${_curl_out##*|}"

# Convert fractional seconds → milliseconds (portable: no bc dep)
RESPONSE_TIME_MS=$(python3 -c "print(round(float('${RESPONSE_TIME_RAW}') * 1000))" 2>/dev/null || echo "0")

# Determine health: 0xx = unreachable, 5xx = server error → exit 1
OK=true
if [[ "$HTTP_STATUS" == "000" ]]; then
  OK=false
  REASON="unreachable or timed out"
elif [[ "$HTTP_STATUS" =~ ^5 ]]; then
  OK=false
  REASON="HTTP $HTTP_STATUS"
else
  REASON=""
fi

if $JSON_MODE; then
  python3 -c "
import json
d = {
    'url':              '$URL',
    'http_status':      int('$HTTP_STATUS') if '$HTTP_STATUS'.isdigit() else 0,
    'response_time_ms': $RESPONSE_TIME_MS,
    'ok':               $( $OK && echo 'True' || echo 'False' ),
    'checked_at':       '$NOW_ISO',
}
if '$REASON':
    d['reason'] = '$REASON'
print(json.dumps(d, indent=2))
"
else
  _icon="✅"
  $OK || _icon="🔴"
  echo "$_icon $URL → HTTP $HTTP_STATUS (${RESPONSE_TIME_MS}ms)"
fi

$OK && exit 0 || exit 1
