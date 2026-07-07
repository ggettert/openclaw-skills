#!/usr/bin/env bash
# ecs-health.sh — ECS service status + ALB target group health
#
# Usage:
#   scripts/ecs-health.sh --json <cluster> [--region <r>]
#   scripts/ecs-health.sh <cluster> [--region <r>] [--quiet]
#
# Exit codes:
#   0  — healthy; stdout is the JSON envelope (in --json mode)
#   1  — degraded or unhealthy; stdout is still the JSON envelope
#   2  — script error (missing cluster arg, AWS call failed)
#   3  — missing required dependency (aws, python3)

set -euo pipefail

# ---------------------------------------------------------------------------
# Dependency check
# ---------------------------------------------------------------------------
for _cmd in aws python3; do
  if ! command -v "$_cmd" >/dev/null 2>&1; then
    echo "ecs-health.sh: missing required tool: $_cmd" >&2
    exit 3
  fi
done

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
JSON_MODE=false
QUIET=false
CLUSTER=""
REGION="us-east-1"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)         JSON_MODE=true; shift ;;
    --quiet)        QUIET=true; shift ;;
    --region)       REGION="${2:?--region requires a value}"; shift 2 ;;
    --region=*)     REGION="${1#--region=}"; shift ;;
    --help|-h)
      echo "Usage: $0 [--json] <cluster> [--region <r>] [--quiet]" >&2
      exit 0 ;;
    -*)             echo "ecs-health.sh: unknown option: $1" >&2; exit 2 ;;
    *)              CLUSTER="$1"; shift ;;
  esac
done

if [[ -z "$CLUSTER" ]]; then
  # Fall back to environment variable for backwards compatibility
  CLUSTER="${ECS_CLUSTER:-}"
fi

if [[ -z "$CLUSTER" ]]; then
  echo "ecs-health.sh: cluster name is required (positional arg or ECS_CLUSTER env)" >&2
  exit 2
fi

# Also honour ECS_REGION env if --region not supplied explicitly
[[ "$REGION" == "us-east-1" && -n "${ECS_REGION:-}" ]] && REGION="$ECS_REGION"

NOW_ISO=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
OVERALL="healthy"

TMPDIR_LOCAL=$(mktemp -d)
trap 'rm -rf "$TMPDIR_LOCAL"' EXIT

# ---------------------------------------------------------------------------
# 1. ECS service status
# ---------------------------------------------------------------------------
_detect_services() {
  local _svc_json
  _svc_json=$(aws ecs list-services --cluster "$CLUSTER" --region "$REGION" --output json 2>/dev/null) || true
  [[ -z "$_svc_json" ]] && return
  python3 - "$_svc_json" <<'PY' 2>/dev/null || true
import json, sys
data = json.loads(sys.argv[1])
arns = data.get('serviceArns', [])
print(' '.join(a.split('/')[-1] for a in arns))
PY
}

if [[ -n "${ECS_SERVICES:-}" ]]; then
  IFS=',' read -ra _SERVICES <<< "$ECS_SERVICES"
else
  read -ra _SERVICES <<< "$(_detect_services)"
fi

if [[ ${#_SERVICES[@]} -eq 0 ]]; then
  # No services: emit schema-conformant JSON (no extra "error" field), exit 1 (critical health)
  python3 - "$CLUSTER" "$REGION" "$NOW_ISO" <<'PY'
import json, sys
cluster, region, generated_at = sys.argv[1], sys.argv[2], sys.argv[3]
print(json.dumps({
  "cluster":        cluster,
  "region":         region,
  "generated_at":   generated_at,
  "overall_status": "critical",
  "services":       [],
  "targets":        [],
  "endpoints":      [],
  "certs":          [],
  "logs":           {"errors_categorized": {}, "restart_events": [], "alb_noise_filtered_count": 0},
  "raw":            {},
}, indent=2))
PY
  exit 1
fi

_ecs_raw=$(aws ecs describe-services \
  --cluster "$CLUSTER" \
  --services "${_SERVICES[@]}" \
  --region "$REGION" \
  --output json 2>/dev/null) || _ecs_raw='{"services":[],"failures":[]}'

# Pass raw JSON via stdin — no shell interpolation of AWS output into Python source.
_ecs_parsed=$(echo "$_ecs_raw" | python3 -c '
import json, sys

raw = json.load(sys.stdin)
services_out = []
issues = []

for svc in raw.get("services", []):
    name    = svc.get("serviceName", "?")
    desired = svc.get("desiredCount", 0)
    running = svc.get("runningCount", 0)
    status  = svc.get("status", "UNKNOWN")

    if desired == 0 and status == "ACTIVE":
        svc_status = "scaled_down"
    elif desired == 0:
        svc_status = "unhealthy"
        issues.append(f"{name}: status={status}")
    elif running < desired:
        svc_status = "degraded"
        issues.append(f"{name}: {running}/{desired} tasks running")
    elif status != "ACTIVE":
        svc_status = "unhealthy"
        issues.append(f"{name}: status={status}")
    else:
        svc_status = "healthy"

    services_out.append({
        "name": name,
        "desired": desired,
        "running": running,
        "status": status,
        "health": svc_status,
    })

for f in raw.get("failures", []):
    arn    = f.get("arn", "unknown")
    reason = f.get("reason", "unknown")
    name   = arn.split("/")[-1] if "/" in arn else arn
    issues.append(f"{name}: FAILURE - {reason}")
    services_out.append({"name": name, "desired": 0, "running": 0, "status": "FAILED", "health": "critical"})

overall = "healthy"
if any(s["health"] in ("critical", "unhealthy") for s in services_out):
    overall = "critical"
elif any(s["health"] == "degraded" for s in services_out):
    overall = "degraded"

print(json.dumps({"overall": overall, "services": services_out, "issues": issues}))
' 2>/dev/null) || _ecs_parsed='{"overall":"critical","services":[],"issues":["Failed to parse ECS response"]}'

_ecs_overall=$(echo "$_ecs_parsed" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("overall","critical"))' 2>/dev/null || echo "critical")
[[ "$_ecs_overall" == "critical" ]] && OVERALL="critical"
[[ "$_ecs_overall" == "degraded" && "$OVERALL" == "healthy" ]] && OVERALL="degraded"

echo "$_ecs_parsed" > "$TMPDIR_LOCAL/ecs.json"

# ---------------------------------------------------------------------------
# 2. ALB target group health
# ---------------------------------------------------------------------------
_alb_raw=$(aws elbv2 describe-target-groups --region "$REGION" --output json 2>/dev/null) \
  || _alb_raw='{"TargetGroups":[]}'

# Pass ALB raw JSON via stdin; REGION via argv — no shell interpolation into Python.
# Fix: health=="error" (AWS API failure) rolls up to "degraded", never "healthy".
_alb_parsed=$(echo "$_alb_raw" | python3 -c '
import json, subprocess, sys

region = sys.argv[1]

try:
    tgs = json.load(sys.stdin).get("TargetGroups", [])
except Exception as e:
    print(json.dumps({"overall": "error", "targets": [], "error": str(e)}))
    sys.exit(0)

targets_out = []
issues = []

for tg in tgs:
    name   = tg.get("TargetGroupName", "?")
    arn    = tg.get("TargetGroupArn", "")
    result = subprocess.run(
        ["aws", "elbv2", "describe-target-health",
         "--target-group-arn", arn,
         "--region", region,
         "--output", "json"],
        capture_output=True, text=True
    )
    if result.returncode != 0:
        targets_out.append({"target_group": name, "healthy_count": 0, "unhealthy_count": 0, "health": "error"})
        continue

    healths = json.loads(result.stdout).get("TargetHealthDescriptions", [])
    healthy   = sum(1 for h in healths if h.get("TargetHealth", {}).get("State") == "healthy")
    unhealthy = sum(1 for h in healths if h.get("TargetHealth", {}).get("State") != "healthy")
    total     = len(healths)

    if total == 0:
        tg_health = "empty"
    elif unhealthy > 0:
        tg_health = "degraded"
        issues.append(f"{name}: {unhealthy}/{total} targets unhealthy")
    else:
        tg_health = "healthy"

    targets_out.append({
        "target_group": name,
        "healthy_count": healthy,
        "unhealthy_count": unhealthy,
        "health": tg_health,
    })

# "error", "degraded", and "empty" must all roll up to at least "degraded" — never "healthy"
# "empty" = no registered targets (no healthy targets serving traffic)
overall = "healthy"
if any(t["health"] in ("empty", "error", "degraded") for t in targets_out):
    overall = "degraded"
print(json.dumps({"overall": overall, "targets": targets_out, "issues": issues}))
' "$REGION" 2>/dev/null) || _alb_parsed='{"overall":"error","targets":[],"issues":["ALB query failed"]}'

_alb_overall=$(echo "$_alb_parsed" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("overall","error"))' 2>/dev/null || echo "error")
[[ "$_alb_overall" == "degraded" && "$OVERALL" == "healthy" ]] && OVERALL="degraded"
# "error" from ALB query failure also rolls up to at least degraded at cluster level
[[ "$_alb_overall" == "error" && "$OVERALL" == "healthy" ]] && OVERALL="degraded"

echo "$_alb_parsed" > "$TMPDIR_LOCAL/alb.json"

# ---------------------------------------------------------------------------
# Merge and emit final JSON
# ---------------------------------------------------------------------------
# Pass cluster/region/timestamps via argv; read component JSONs from temp files.
FINAL_JSON=$(python3 - "$CLUSTER" "$REGION" "$NOW_ISO" "$OVERALL" "$TMPDIR_LOCAL" <<'PY'
import json, sys

cluster, region, generated_at, overall, tmpdir = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]

ecs = json.loads(open(f"{tmpdir}/ecs.json").read())
alb = json.loads(open(f"{tmpdir}/alb.json").read())

out = {
    "cluster":        cluster,
    "region":         region,
    "generated_at":   generated_at,
    "overall_status": overall,
    "services":       ecs.get("services", []),
    "targets":        alb.get("targets", []),
    "endpoints":      [],
    "certs":          [],
    "logs": {
        "errors_categorized":    {},
        "restart_events":        [],
        "alb_noise_filtered_count": 0,
    },
    "raw": {
        "ecs": ecs,
        "alb": alb,
    },
}
print(json.dumps(out, indent=2))
PY
) 2>/dev/null

if [[ -z "$FINAL_JSON" ]]; then
  echo "ecs-health.sh: failed to build final JSON" >&2
  exit 2
fi

if $JSON_MODE; then
  echo "$FINAL_JSON"
elif ! $QUIET; then
  _status_icon="✅"
  [[ "$OVERALL" == "degraded" ]] && _status_icon="⚠️"
  [[ "$OVERALL" == "critical" ]] && _status_icon="🔴"
  echo "$_status_icon ECS health ($CLUSTER/$REGION): $OVERALL"
fi

[[ "$OVERALL" == "healthy" ]] && exit 0 || exit 1
