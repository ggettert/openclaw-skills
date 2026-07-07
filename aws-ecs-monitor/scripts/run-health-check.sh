#!/usr/bin/env bash
# run-health-check.sh — ECS health orchestrator with optional Lobster path
#
# Detects whether Lobster is available and uses the structured workflow when
# it is; falls back to the direct pipe-through pattern otherwise.
#
# Usage:
#   scripts/run-health-check.sh <cluster> [options]
#   ECS_CLUSTER=my-cluster scripts/run-health-check.sh [options]
#
# Options:
#   --region <r>       AWS region (default: us-east-1 or ECS_REGION)
#   --endpoint <url>   HTTP endpoint to probe (optional)
#   --ssl-host <host>  Hostname for SSL cert check (optional)
#   --minutes <n>      CloudWatch lookback window in minutes (default: 30)
#   --no-lobster       Force direct fallback even if Lobster is installed
#   --lobster-mode     Require Lobster; exit 3 if not available
#   --tool-mode        Pass --mode tool to Lobster (JSON envelope output)
#   --dry-run          Pass --dry-run to Lobster (plan only, no AWS calls)
#   --json             Pass --json to individual scripts (fallback path)
#   --help, -h         Show this help
#
# Exit codes:
#   0  — healthy
#   1  — degraded or unhealthy
#   2  — script / config error
#   3  — missing dependency (Lobster required but not available)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
CLUSTER="${ECS_CLUSTER:-}"
REGION="${ECS_REGION:-us-east-1}"
ENDPOINT=""
SSL_HOST=""
MINUTES=30
FORCE_DIRECT=false
REQUIRE_LOBSTER=false
TOOL_MODE=false
DRY_RUN=false
JSON_MODE=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --region)       REGION="${2:?--region requires a value}"; shift 2 ;;
    --region=*)     REGION="${1#--region=}"; shift ;;
    --endpoint)     ENDPOINT="${2:?--endpoint requires a value}"; shift 2 ;;
    --endpoint=*)   ENDPOINT="${1#--endpoint=}"; shift ;;
    --ssl-host)     SSL_HOST="${2:?--ssl-host requires a value}"; shift 2 ;;
    --ssl-host=*)   SSL_HOST="${1#--ssl-host=}"; shift ;;
    --minutes)      MINUTES="${2:?--minutes requires a value}"; shift 2 ;;
    --minutes=*)    MINUTES="${1#--minutes=}"; shift ;;
    --no-lobster)   FORCE_DIRECT=true; shift ;;
    --lobster-mode) REQUIRE_LOBSTER=true; shift ;;
    --tool-mode)    TOOL_MODE=true; shift ;;
    --dry-run)      DRY_RUN=true; shift ;;
    --json)         JSON_MODE=true; shift ;;
    --help|-h)
      sed -n '2,/^$/p' "$0" | grep '^#' | sed 's/^# \?//'
      exit 0 ;;
    -*)             echo "run-health-check.sh: unknown option: $1" >&2; exit 2 ;;
    *)              CLUSTER="$1"; shift ;;
  esac
done

if [[ -z "$CLUSTER" ]]; then
  echo "run-health-check.sh: cluster name is required (positional arg or ECS_CLUSTER env)" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Lobster detection
# ---------------------------------------------------------------------------
_LOBSTER_BIN=""
if ! $FORCE_DIRECT; then
  if command -v lobster >/dev/null 2>&1; then
    _LOBSTER_BIN="lobster"
  elif command -v npx >/dev/null 2>&1 && npx --no-install @clawdbot/lobster version >/dev/null 2>&1; then
    _LOBSTER_BIN="npx @clawdbot/lobster"
  fi
fi

if $REQUIRE_LOBSTER && [[ -z "$_LOBSTER_BIN" ]]; then
  echo "run-health-check.sh: Lobster not found and --lobster-mode was requested" >&2
  echo "  Install: npm install -g @clawdbot/lobster" >&2
  exit 3
fi

# ---------------------------------------------------------------------------
# Lobster path
# ---------------------------------------------------------------------------
if [[ -n "$_LOBSTER_BIN" ]]; then
  WORKFLOW="${SCRIPT_DIR}/ecs-health-workflow.lobster"
  if [[ ! -f "$WORKFLOW" ]]; then
    echo "run-health-check.sh: workflow file not found: $WORKFLOW" >&2
    echo "  Falling back to direct execution." >&2
    _LOBSTER_BIN=""  # fall through to direct path below
  fi
fi

if [[ -n "$_LOBSTER_BIN" ]]; then
  # Build JSON safely via Python heredoc — shell values passed through env,
  # never interpolated into Python source code.
  ARGS_JSON=$(CLUSTER="$CLUSTER" REGION="$REGION" ENDPOINT="$ENDPOINT" SSL_HOST="$SSL_HOST" MINUTES="$MINUTES" \
    python3 - <<'PY'
import json, os
print(json.dumps({
    "cluster":  os.environ["CLUSTER"],
    "region":   os.environ["REGION"],
    "endpoint": os.environ["ENDPOINT"],
    "ssl_host": os.environ["SSL_HOST"],
    "minutes":  int(os.environ["MINUTES"]),
}))
PY
)

  # The workflow uses relative paths (scripts/...) so Lobster must run from
  # the skill root.  We cd there before exec/capture; the direct fallback
  # below still uses absolute SCRIPT_DIR paths and is unaffected.
  SKILL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

  LOBSTER_CMD=($_LOBSTER_BIN run)
  $TOOL_MODE && LOBSTER_CMD+=(--mode tool)
  $DRY_RUN   && LOBSTER_CMD+=(--dry-run)
  LOBSTER_CMD+=(--file "$WORKFLOW" --args-json "$ARGS_JSON")

  # Dry-run: just print the plan and pass through Lobster's exit code.
  # No JSON to parse; exec replaces this process entirely.
  if $DRY_RUN; then
    cd "$SKILL_DIR"
    exec "${LOBSTER_CMD[@]}"
    echo "run-health-check.sh: Lobster exec failed unexpectedly" >&2
    exit 2
  fi

  cd "$SKILL_DIR"

  # Normal / tool-mode: capture Lobster stdout so we can translate the final
  # merge exit code into a health-style code.  The merge step is wrapped with
  # lobster-safe-run.sh so Lobster exits 0 for both healthy and degraded
  # results; this script owns the health exit-code translation.
  #
  # Use `|| LOBSTER_RC=$?` so that set -e does not terminate the script before
  # the error-handling block below can run (command substitution failures are
  # treated as compound-command failures under set -e).
  LOBSTER_RC=0
  LOBSTER_OUT=$( "${LOBSTER_CMD[@]}" ) || LOBSTER_RC=$?

  if [[ $LOBSTER_RC -ne 0 ]]; then
    # Unexpected Lobster workflow failure (not a health-status issue).
    echo "run-health-check.sh: Lobster workflow failed unexpectedly (rc=${LOBSTER_RC})" >&2
    [[ -n "$LOBSTER_OUT" ]] && printf '%s\n' "$LOBSTER_OUT" >&2
    exit 2
  fi

  if $TOOL_MODE; then
    # In tool-mode Lobster wraps output in its own JSON envelope; the caller
    # is responsible for parsing overall_status from that envelope.  Exit 0
    # since the workflow itself succeeded; health status lives in the payload.
    printf '%s\n' "$LOBSTER_OUT"
    exit 0
  fi

  # Normal mode: normalize Lobster output shape.
  # Lobster may emit the ecs-health-v0 object directly, or wrap it in a
  # one-element list [ { ... } ].  Unwrap the singleton list; pass an object
  # through unchanged.  Unrecognized shapes are rejected with rc=2 and useful
  # stderr so diagnostics are not lost.
  HEALTH_JSON=$(LOBSTER_RAW="$LOBSTER_OUT" python3 - <<'PY'
import json, os, sys
raw = os.environ.get("LOBSTER_RAW", "")
try:
    parsed = json.loads(raw)
except json.JSONDecodeError as e:
    print("run-health-check.sh: Lobster output is not valid JSON: {}".format(e), file=sys.stderr)
    print(raw, file=sys.stderr)
    sys.exit(2)
if isinstance(parsed, list):
    if len(parsed) == 1 and isinstance(parsed[0], dict):
        parsed = parsed[0]
    else:
        print("run-health-check.sh: unexpected Lobster output shape (list with {} elements)".format(len(parsed)), file=sys.stderr)
        print(raw, file=sys.stderr)
        sys.exit(2)
if not isinstance(parsed, dict):
    print("run-health-check.sh: unexpected Lobster output shape (expected object or singleton list)", file=sys.stderr)
    print(raw, file=sys.stderr)
    sys.exit(2)
print(json.dumps(parsed))
PY
  ) || exit $?

  # Emit the normalized ecs-health-v0 object to stdout.
  printf '%s\n' "$HEALTH_JSON"

  # Parse overall_status from the top-level JSON object and translate to
  # standard health exit code.  Use Python for reliable parsing — a sed/grep
  # regex can accidentally match a nested overall_status field (e.g., inside
  # the raw section produced by merge-health-report.py).
  _OVERALL=$(HEALTH_JSON="$HEALTH_JSON" python3 - <<'PY'
import json, os, sys
try:
    d = json.loads(os.environ.get("HEALTH_JSON", "{}"))
except json.JSONDecodeError:
    sys.exit(0)  # empty result; caller handles missing status
print(d.get("overall_status", ""))
PY
  )
  case "$_OVERALL" in
    healthy)                 exit 0 ;;
    degraded|critical|error) exit 1 ;;
    "")
      echo "run-health-check.sh: could not parse overall_status from Lobster output" >&2
      exit 2 ;;
    *)
      # Unknown status — treat as degraded.
      exit 1 ;;
  esac
fi

# ---------------------------------------------------------------------------
# Direct fallback path (no Lobster)
# ---------------------------------------------------------------------------
# _component — run a health sub-script, absorbing exit 1 (degraded/unhealthy
# health signal) so that set -e does not abort the aggregation group before all
# components have contributed their JSON.  Exit codes ≥ 2 (script/config
# errors) are propagated unchanged, matching the lobster-safe-run.sh pattern
# used in the Lobster path.
_component() {
  local _rc=0
  "$@" || _rc=$?
  return $(( _rc == 1 ? 0 : _rc ))
}

_run_direct() {
  # Component scripts must always emit JSON so merge-health-report.py can
  # parse their output — always pass --json regardless of JSON_MODE.
  # JSON_MODE (--json on this script) was originally intended to propagate to
  # sub-scripts, but because merge-health-report.py always requires JSON
  # input, omitting --json from the components would feed non-JSON into the
  # merger and produce corrupt output.
  {
    _component "$SCRIPT_DIR/ecs-health.sh" --json "$CLUSTER" --region "$REGION"

    ECS_CLUSTER="$CLUSTER" ECS_REGION="$REGION" \
      _component "$SCRIPT_DIR/cloudwatch-logs.sh" diagnose --json --minutes "$MINUTES"

    if [[ -n "$ENDPOINT" ]]; then
      _component "$SCRIPT_DIR/probe-endpoint.sh" --json "$ENDPOINT"
    fi

    if [[ -n "$SSL_HOST" ]]; then
      _component "$SCRIPT_DIR/ssl-check.sh" --json "$SSL_HOST"
    fi
  } | "$SCRIPT_DIR/merge-health-report.py" --json
}

_run_direct
