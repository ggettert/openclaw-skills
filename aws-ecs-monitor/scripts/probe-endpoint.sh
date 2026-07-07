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
#   3  — missing required dependency (curl, python3)

set -euo pipefail

# ---------------------------------------------------------------------------
# Dependency check
# ---------------------------------------------------------------------------
for _cmd in curl python3; do
  if ! command -v "$_cmd" >/dev/null 2>&1; then
    echo "probe-endpoint.sh: missing required tool: $_cmd" >&2
    exit 3
  fi
done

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

# Convert fractional seconds → milliseconds (argv; no shell interpolation into Python)
RESPONSE_TIME_MS=$(python3 - "$RESPONSE_TIME_RAW" <<'PY'
import sys
try:
    print(round(float(sys.argv[1]) * 1000))
except Exception:
    print(0)
PY
) 2>/dev/null || RESPONSE_TIME_MS=0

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
  _ok_str=$($OK && echo "true" || echo "false")
  python3 - "$URL" "$HTTP_STATUS" "$RESPONSE_TIME_MS" "$_ok_str" "$NOW_ISO" "$REASON" <<'PY'
import json, sys
url, http_status_str, rtime_ms_str, ok_str, checked_at, reason = sys.argv[1:7]
d = {
    "url":              url,
    "http_status":      int(http_status_str) if http_status_str.isdigit() else 0,
    "response_time_ms": int(rtime_ms_str) if rtime_ms_str.lstrip("-").isdigit() else 0,
    "ok":               ok_str == "true",
    "checked_at":       checked_at,
}
if reason:
    d["reason"] = reason
print(json.dumps(d, indent=2))
PY
else
  _icon="✅"
  $OK || _icon="🔴"
  echo "$_icon $URL → HTTP $HTTP_STATUS (${RESPONSE_TIME_MS}ms)"
fi

$OK && exit 0 || exit 1
