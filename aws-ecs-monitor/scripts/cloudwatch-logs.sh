#!/usr/bin/env bash
# cloudwatch-logs.sh - CloudWatch log pull, categorization, and restart detection
#
# Usage:
#   scripts/cloudwatch-logs.sh diagnose --json [--minutes N]
#   scripts/cloudwatch-logs.sh pull <service> [--minutes N] [--json]
#   scripts/cloudwatch-logs.sh errors <service|all> [--minutes N] [--json]
#   scripts/cloudwatch-logs.sh restarts <service> [--minutes N] [--json]
#   scripts/cloudwatch-logs.sh summary [--minutes N] [--json]
#
# Required environment:
#   ECS_CLUSTER        ECS cluster name
#
# Optional environment:
#   ECS_REGION         AWS region (default: us-east-1)
#   ECS_SERVICES       Comma-separated service names (auto-detect if unset)
#   ECS_LOG_PATTERN    Log group pattern with {service} placeholder (default: /ecs/{service})
#
# Exit codes:
#   0  - success / no issues found
#   1  - issues found (usable JSON still emitted in --json mode)
#   2  - script error (missing required config or dep)
#   3  - missing required dependency (aws, python3)

set -euo pipefail

# ---------------------------------------------------------------------------
# Dependency check
# ---------------------------------------------------------------------------
for _cmd in aws python3; do
  if ! command -v "$_cmd" >/dev/null 2>&1; then
    echo "cloudwatch-logs.sh: missing required tool: $_cmd" >&2
    exit 3
  fi
done

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
if [[ -z "${ECS_CLUSTER:-}" ]]; then
  echo "cloudwatch-logs.sh: ECS_CLUSTER environment variable is required" >&2
  exit 2
fi

CLUSTER="${ECS_CLUSTER}"
REGION="${ECS_REGION:-us-east-1}"
LOG_PATTERN="${ECS_LOG_PATTERN:-/ecs/{service}}"

# ---------------------------------------------------------------------------
# Service detection
# ---------------------------------------------------------------------------
_detect_services() {
  local _svc_json
  _svc_json=$(aws ecs list-services --cluster "$CLUSTER" --region "$REGION" --output json 2>/dev/null) || true
  [[ -z "$_svc_json" ]] && return
  python3 - "$_svc_json" <<'PY' 2>/dev/null || true
import json, sys
data = json.loads(sys.argv[1])
print(' '.join(a.split('/')[-1] for a in data.get('serviceArns', [])))
PY
}

declare -a ALL_SERVICES
if [[ -n "${ECS_SERVICES:-}" ]]; then
  IFS=',' read -ra ALL_SERVICES <<< "$ECS_SERVICES"
else
  read -ra ALL_SERVICES <<< "$(_detect_services)"
fi

if [[ ${#ALL_SERVICES[@]} -eq 0 ]]; then
  echo "cloudwatch-logs.sh: no services found in cluster '$CLUSTER'" >&2
  exit 2
fi

# Build log-group map
declare -A LOG_GROUPS
for _svc in "${ALL_SERVICES[@]}"; do
  LOG_GROUPS[$_svc]="${LOG_PATTERN//\{service\}/$_svc}"
done

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
COMMAND=""
SERVICE="all"
MINUTES=60
LIMIT=200
FILTER=""
JSON_OUT=false
VERBOSE=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    pull|errors|diagnose|restarts|summary) COMMAND="$1"; shift ;;
    --json)    JSON_OUT=true; shift ;;
    --verbose) VERBOSE=true; shift ;;
    --minutes) MINUTES="${2:?--minutes requires a value}"; shift 2 ;;
    --minutes=*) MINUTES="${1#--minutes=}"; shift ;;
    --limit)   LIMIT="${2:?--limit requires a value}"; shift 2 ;;
    --limit=*) LIMIT="${1#--limit=}"; shift ;;
    --filter)  FILTER="${2:?--filter requires a value}"; shift 2 ;;
    --filter=*) FILTER="${1#--filter=}"; shift ;;
    --help|-h)
      echo "Usage: $0 <command> [service] [--json] [--minutes N] [--limit N]" >&2
      echo "Commands: pull, errors, diagnose, restarts, summary" >&2
      exit 0 ;;
    -*)  echo "cloudwatch-logs.sh: unknown option: $1" >&2; exit 2 ;;
    *)   SERVICE="$1"; shift ;;
  esac
done

if [[ -z "$COMMAND" ]]; then
  echo "cloudwatch-logs.sh: command is required (pull|errors|diagnose|restarts|summary)" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
_resolve_services() {
  local svc="$1"
  if [[ "$svc" == "all" ]]; then
    echo "${ALL_SERVICES[*]}"
    return
  fi
  for s in "${ALL_SERVICES[@]}"; do
    [[ "$s" == "$svc" ]] && echo "$svc" && return
  done
  echo "cloudwatch-logs.sh: unknown service '$svc' (known: ${ALL_SERVICES[*]})" >&2
  exit 2
}

_pull_logs() {
  local svc="$1" log_group="${LOG_GROUPS[$1]}"
  local start_ms end_ms
  # Pass MINUTES via argv - no shell interpolation into Python
  start_ms=$(python3 - "$MINUTES" <<'PY'
import time, sys
print(int((time.time() - int(sys.argv[1]) * 60) * 1000))
PY
)
  end_ms=$(python3 -c 'import time; print(int(time.time() * 1000))')

  local _cmd=(aws logs filter-log-events
    --log-group-name "$log_group"
    --region "$REGION"
    --start-time "$start_ms"
    --end-time "$end_ms"
    --limit "$LIMIT"
    --output json)
  [[ -n "$FILTER" ]] && _cmd+=(--filter-pattern "$FILTER")
  "${_cmd[@]}" 2>/dev/null || echo '{"events":[]}'
}

# ---------------------------------------------------------------------------
# cmd: pull - raw log events
# ---------------------------------------------------------------------------
cmd_pull() {
  for svc in $(_resolve_services "$SERVICE"); do
    local raw; raw=$(_pull_logs "$svc")
    local lg="${LOG_GROUPS[$svc]}"
    if $JSON_OUT; then
      # Pass svc/lg/minutes via argv - no shell interpolation into Python
      echo "$raw" | python3 -c '
import json, sys
svc, lg, minutes = sys.argv[1], sys.argv[2], int(sys.argv[3])
d = json.load(sys.stdin)
events = d.get("events", [])
print(json.dumps({"service": svc, "log_group": lg, "minutes": minutes, "count": len(events), "events": events}, indent=2))
' "$svc" "$lg" "$MINUTES"
    else
      local cnt; cnt=$(echo "$raw" | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("events",[])))')
      echo "=== $svc ($lg) - $cnt events in last ${MINUTES}m ==="
      python3 - "$raw" <<'PY' 2>/dev/null
import json, sys, datetime
for e in json.loads(sys.argv[1]).get('events', []):
    ts = datetime.datetime.fromtimestamp(e['timestamp']/1000, datetime.timezone.utc).strftime('%H:%M:%S')
    m  = e.get('message', '').strip(); m = m[:500]+'...' if len(m) > 500 else m
    print(f'  [{ts}] {m}')
PY
      echo ""
    fi
  done
}

# ---------------------------------------------------------------------------
# cmd: errors - filter for error-level log lines
# ---------------------------------------------------------------------------
cmd_errors() {
  local _orig_filter="$FILTER"
  FILTER='?ERROR ?error ?panic ?fatal ?FATAL ?"level":"error" ?Traceback ?Exception'
  local _found=false
  for svc in $(_resolve_services "$SERVICE"); do
    local raw; raw=$(_pull_logs "$svc")
    local cnt; cnt=$(echo "$raw" | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("events",[])))' 2>/dev/null || echo 0)
    if [[ "$cnt" -gt 0 ]]; then
      _found=true
      if $JSON_OUT; then
        # Pass svc via argv - no shell interpolation into Python
        echo "$raw" | python3 -c '
import json, sys
svc = sys.argv[1]
d = json.load(sys.stdin); e = d.get("events", [])
print(json.dumps({"service": svc, "error_count": len(e), "events": e}, indent=2))
' "$svc"
      else
        echo "🔴 $svc - $cnt error(s) in last ${MINUTES}m:"
        python3 - "$raw" <<'PY' 2>/dev/null
import json, sys, datetime
for e in json.loads(sys.argv[1]).get('events', []):
    ts = datetime.datetime.fromtimestamp(e['timestamp']/1000, datetime.timezone.utc).strftime('%H:%M:%S')
    m  = e.get('message', '').strip(); m = m[:300]+'...' if len(m) > 300 else m
    print(f'  [{ts}] {m}')
PY
        echo ""
      fi
    else
      $JSON_OUT || echo "✅ $svc - no errors in last ${MINUTES}m"
    fi
  done
  FILTER="$_orig_filter"
  [[ "$_found" == "true" ]] && return 1 || return 0
}

# ---------------------------------------------------------------------------
# cmd: diagnose - categorize errors per service, ALB noise filter applied
# ---------------------------------------------------------------------------
cmd_diagnose() {
  local _all_categorized='{}'
  local _restart_events='[]'
  local _alb_noise_count=0
  local _issues=false

  for svc in $(_resolve_services "$SERVICE"); do
    local raw; raw=$(_pull_logs "$svc")

    # Pass svc via argv so no shell variables are interpolated into Python source.
    # stdin carries the raw log JSON; argv[1] carries the service name.
    local _result
    _result=$(echo "$raw" | python3 -c '
import json, sys, re, datetime

svc = sys.argv[1]
events = json.load(sys.stdin).get("events", [])

# Error categories (matching the local skill logic)
categories = {
    "panic":            r"(?i)\bpanic\b",
    "fatal":            r"(?i)\bfatal\b",
    "oom":              r"(?i)(out of memory|OOMKilled|oom_kill)",
    "timeout":          r"(?i)(timeout|timed out|deadline exceeded)",
    "connection_error": r"(?i)(connection refused|connection reset|ECONNREFUSED)",
    "http_5xx":         r"HTTP/\d \"\d{3}\"|\bstatus[=: ]+5\d{2}",
    "python_traceback": r"Traceback \(most recent call last\)",
    "exception":        r"(?i)\bexception\b",
    "auth_error":       r"(?i)(permission denied|unauthorized|forbidden|AccessDenied)",
    "structured_error": r"\"level\"\s*:\s*\"error\"",
    "error":            r"(?i)\bERROR\b",
}

# ALB health-check noise filter
ALB_NOISE_PATTERN = re.compile(r"\"(GET|HEAD) /health(check|z|/check)? HTTP/\d")

counts   = {k: 0 for k in categories}
noise    = 0
restarts = []

# Startup / shutdown patterns for restart detection
startup_re  = re.compile(r"(?i)(starting|started|listening|running on|ready|uvicorn running|gin-gonic|next start)")
shutdown_re = re.compile(r"(?i)(shutting down|stopped|sigterm|sigquit|graceful shutdown)")

for e in events:
    msg = e.get("message", "")
    ts  = datetime.datetime.fromtimestamp(
        e["timestamp"]/1000, datetime.timezone.utc
    ).strftime("%Y-%m-%dT%H:%M:%SZ")

    if ALB_NOISE_PATTERN.search(msg):
        noise += 1
        continue

    for cat, pat in categories.items():
        if re.search(pat, msg):
            counts[cat] += 1

    # Determine restart event kind before appending (fixes missing "kind" field)
    is_startup  = bool(startup_re.search(msg))
    is_shutdown = bool(shutdown_re.search(msg))
    if is_startup or is_shutdown:
        kind = "startup" if is_startup else "shutdown"
        restarts.append({"timestamp": ts, "kind": kind, "message": msg.strip()[:200], "service": svc})

non_zero = {k: v for k, v in counts.items() if v > 0}
print(json.dumps({
    "service":            svc,
    "errors_categorized": non_zero,
    "restart_events":     restarts,
    "alb_noise_filtered": noise,
    "has_issues":         bool(non_zero),
}))
' "$svc" 2>/dev/null) || _result='{"service":"'"$svc"'","errors_categorized":{},"restart_events":[],"alb_noise_filtered":0,"has_issues":false}'

    if $JSON_OUT; then
      echo "$_result"
      # Honor has_issues even in JSON mode so exit code is correct (fix for diagnose --json)
      local _has_issues_j; _has_issues_j=$(echo "$_result" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("has_issues",False))' 2>/dev/null || echo False)
      [[ "$_has_issues_j" == "True" ]] && _issues=true
    else
      local _has_issues; _has_issues=$(echo "$_result" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("has_issues",False))' 2>/dev/null || echo False)
      if [[ "$_has_issues" == "True" ]]; then
        _issues=true
        echo "⚠️  $svc issues:"
        python3 - "$_result" <<'PY' 2>/dev/null
import json, sys
d = json.loads(sys.argv[1])
for cat, cnt in d.get('errors_categorized', {}).items():
    print(f'  {cat}: {cnt}')
print(f'  restarts detected: {len(d.get("restart_events", []))}')
PY
        echo ""
      else
        $VERBOSE && echo "✅ $svc - no categorized errors"
      fi
    fi
  done

  if [[ "$_issues" == "true" ]]; then return 1; fi
  return 0
}

# ---------------------------------------------------------------------------
# cmd: restarts - detect container restart events
# ---------------------------------------------------------------------------
cmd_restarts() {
  local _orig_filter="$FILTER"
  FILTER='?"Shutting down" ?"Starting" ?"started" ?"listening" ?"SIGTERM" ?"signal"'
  for svc in $(_resolve_services "$SERVICE"); do
    local raw; raw=$(_pull_logs "$svc")
    if $JSON_OUT; then
      # Pass svc/minutes via argv - no shell interpolation into Python
      echo "$raw" | python3 -c '
import json, sys, re, datetime

svc, minutes = sys.argv[1], int(sys.argv[2])
events = json.load(sys.stdin).get("events", [])
startup_re  = re.compile(r"(?i)(starting|started|listening|running on|ready)")
shutdown_re = re.compile(r"(?i)(shutting down|stopped|sigterm|graceful)")

restarts = []
for e in events:
    msg = e.get("message", "").strip()
    ts  = datetime.datetime.fromtimestamp(
        e["timestamp"]/1000, datetime.timezone.utc
    ).strftime("%Y-%m-%dT%H:%M:%SZ")
    kind = None
    if startup_re.search(msg):  kind = "startup"
    if shutdown_re.search(msg): kind = "shutdown"
    if kind:
        restarts.append({"timestamp": ts, "kind": kind, "message": msg[:200]})

print(json.dumps({"service": svc, "restart_events": restarts, "count": len(restarts), "minutes": minutes}, indent=2))
' "$svc" "$MINUTES"
    else
      local cnt; cnt=$(echo "$raw" | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("events",[])))' 2>/dev/null || echo 0)
      echo "=== $svc - restart scan (${MINUTES}m, $cnt candidate events) ==="
      python3 - "$raw" <<'PY' 2>/dev/null
import json, sys, re, datetime
events = json.loads(sys.argv[1]).get('events', [])
startup_re  = re.compile(r'(?i)(starting|started|listening|running on|ready)')
shutdown_re = re.compile(r'(?i)(shutting down|stopped|sigterm|graceful)')
for e in events:
    msg = e.get('message', '').strip()
    ts  = datetime.datetime.fromtimestamp(e['timestamp']/1000, datetime.timezone.utc).strftime('%H:%M:%S')
    if startup_re.search(msg):  print(f'  🟢 [{ts}] {msg[:200]}')
    if shutdown_re.search(msg): print(f'  🔴 [{ts}] {msg[:200]}')
print()
PY
    fi
  done
  FILTER="$_orig_filter"
}

# ---------------------------------------------------------------------------
# cmd: summary - brief counts across all services
# ---------------------------------------------------------------------------
cmd_summary() {
  if $JSON_OUT; then
    # Run diagnose in JSON mode for all services; caller can post-process
    SERVICE="all"
    cmd_diagnose
  else
    echo "=== CloudWatch Summary - last ${MINUTES}m (cluster: $CLUSTER) ==="
    for svc in "${ALL_SERVICES[@]}"; do
      local raw; raw=$(_pull_logs "$svc")
      local cnt; cnt=$(echo "$raw" | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("events",[])))' 2>/dev/null || echo 0)
      echo "  $svc: $cnt log events"
    done
  fi
}

# ---------------------------------------------------------------------------
# Main dispatch
# ---------------------------------------------------------------------------
case "$COMMAND" in
  pull)     cmd_pull ;;
  errors)   cmd_errors ;;
  diagnose) cmd_diagnose ;;
  restarts) cmd_restarts ;;
  summary)  cmd_summary ;;
  *)        echo "cloudwatch-logs.sh: unknown command: $COMMAND" >&2; exit 2 ;;
esac
