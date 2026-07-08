#!/usr/bin/env bash
# run.sh — offline tests for scripts/merge-health-report.py
# No AWS credentials or network access required.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SKILL_DIR="$REPO_ROOT/aws-ecs-monitor"
MERGE="$SKILL_DIR/scripts/merge-health-report.py"
FIXTURES="$SCRIPT_DIR/fixtures"
JSON_EVAL="$SCRIPT_DIR/json_eval.py"

PASS=0
FAIL=0

# ── helpers ────────────────────────────────────────────────────────────────

pass() { echo "  PASS: $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

assert_field() {
  local label="$1" json="$2" field="$3" expected="$4"
  local actual
  actual=$(python3 "$JSON_EVAL" "d$field" <<<"$json" 2>/dev/null || echo "__PARSE_ERROR__")
  if [[ "$actual" == "$expected" ]]; then
    pass "$label (${field}=${expected})"
  else
    fail "$label: expected ${field}=${expected}, got ${actual}"
  fi
}

assert_key_exists() {
  local label="$1" json="$2" field="$3"
  local actual
  actual=$(python3 "$JSON_EVAL" "$field in d" <<<"$json" 2>/dev/null || echo "no")
  if [[ "$actual" == "yes" ]]; then
    pass "$label (key ${field} present)"
  else
    fail "$label: key ${field} missing"
  fi
}

assert_exit() {
  local label="$1" expected_exit="$2"
  shift 2
  local actual_exit=0
  "$@" >/dev/null 2>&1 || actual_exit=$?
  if [[ "$actual_exit" == "$expected_exit" ]]; then
    pass "$label (exit=$expected_exit)"
  else
    fail "$label: expected exit=$expected_exit, got $actual_exit"
  fi
}

# ── TEST 1: single healthy ecs_health blob → exit 0, shape valid ───────────
echo ""
echo "TEST 1: healthy ecs_health blob alone"
OUT=$(python3 "$MERGE" --json < "$FIXTURES/ecs_health_healthy.json")
assert_field "T1 overall_status" "$OUT" '["overall_status"]' "healthy"
assert_field "T1 cluster"        "$OUT" '["cluster"]'        "prod-cluster"
assert_key_exists "T1 services"  "$OUT" '"services"'
assert_key_exists "T1 targets"   "$OUT" '"targets"'
assert_key_exists "T1 endpoints" "$OUT" '"endpoints"'
assert_key_exists "T1 certs"     "$OUT" '"certs"'
assert_key_exists "T1 logs"      "$OUT" '"logs"'
assert_key_exists "T1 raw"       "$OUT" '"raw"'
assert_exit "T1 exit-0 healthy" 0 python3 "$MERGE" --json < "$FIXTURES/ecs_health_healthy.json"

# ── TEST 2: endpoint ok=false → degraded, exit 1 ──────────────────────────
echo ""
echo "TEST 2: single endpoint blob with ok=false → degraded"
OUT=$(python3 "$MERGE" --json < "$FIXTURES/endpoint_down.json"; true)
assert_field "T2 overall_status" "$OUT" '["overall_status"]' "degraded"
assert_exit "T2 exit-1 degraded" 1 python3 "$MERGE" --json < "$FIXTURES/endpoint_down.json"

# ── TEST 3: cert ok=false → degraded ──────────────────────────────────────
echo ""
echo "TEST 3: cert expiring (ok=false) → degraded"
OUT=$(python3 "$MERGE" --json < "$FIXTURES/cert_expiring.json"; true)
assert_field "T3 overall_status" "$OUT" '["overall_status"]' "degraded"
assert_exit "T3 exit-1" 1 python3 "$MERGE" --json < "$FIXTURES/cert_expiring.json"

# ── TEST 4: log_diagnose with has_issues → degraded ───────────────────────
echo ""
echo "TEST 4: log_diagnose blob with has_issues=true → degraded"
OUT=$(python3 "$MERGE" --json < "$FIXTURES/log_diagnose_issues.json"; true)
assert_field "T4 overall_status" "$OUT" '["overall_status"]' "degraded"
# errors should be merged into logs.errors_categorized
OOM=$(python3 "$JSON_EVAL" "d['logs']['errors_categorized'].get('oom',0)" <<<"$OUT" 2>/dev/null || echo 0)
if [[ "$OOM" == "2" ]]; then
  pass "T4 logs.errors_categorized.oom=2"
else
  fail "T4 logs.errors_categorized.oom: expected 2, got $OOM"
fi
RESTARTS=$(python3 "$JSON_EVAL" "len(d['logs']['restart_events'])" <<<"$OUT" 2>/dev/null || echo 0)
if [[ "$RESTARTS" == "2" ]]; then
  pass "T4 restart_events count=2"
else
  fail "T4 restart_events: expected 2, got $RESTARTS"
fi

# ── TEST 5: empty target group forces degraded even if ecs reports healthy ─
echo ""
echo "TEST 5: ecs_health with empty target → overall_status=degraded"
OUT=$(python3 "$MERGE" --json < "$FIXTURES/ecs_health_empty_target.json"; true)
assert_field "T5 overall_status" "$OUT" '["overall_status"]' "degraded"
assert_exit "T5 exit-1" 1 python3 "$MERGE" --json < "$FIXTURES/ecs_health_empty_target.json"

# ── TEST 6: no input → exit 2 ─────────────────────────────────────────────
echo ""
echo "TEST 6: no valid JSON on stdin → exit 2"
assert_exit "T6 exit-2 no-input" 2 python3 "$MERGE" --json < /dev/null
# garbage input also exit 2
assert_exit "T6 exit-2 garbage"  2 bash -c "echo 'not json at all' | python3 '$MERGE' --json"

# ── TEST 7: multi-blob merge (ecs + endpoint + cert) ──────────────────────
echo ""
echo "TEST 7: multi-blob merge — ecs_health + endpoint_ok + cert_ok → healthy"
MULTI=$(cat "$FIXTURES/ecs_health_healthy.json" "$FIXTURES/endpoint_ok.json" "$FIXTURES/cert_ok.json")
OUT=$(echo "$MULTI" | python3 "$MERGE" --json)
assert_field "T7 overall_status" "$OUT" '["overall_status"]' "healthy"
EP_URL=$(python3 "$JSON_EVAL" "d['endpoints'][0]['url']" <<<"$OUT" 2>/dev/null || echo "")
if [[ "$EP_URL" == "https://api.example.com/health" ]]; then
  pass "T7 endpoints[0].url correct"
else
  fail "T7 endpoints[0].url: expected https://api.example.com/health, got '$EP_URL'"
fi
CERT_HOST=$(python3 "$JSON_EVAL" "d['certs'][0]['host']" <<<"$OUT" 2>/dev/null || echo "")
if [[ "$CERT_HOST" == "api.example.com" ]]; then
  pass "T7 certs[0].host correct"
else
  fail "T7 certs[0].host: expected api.example.com, got '$CERT_HOST'"
fi

# ── TEST 8: ecs_health (healthy) + endpoint_down → degraded wins ──────────
echo ""
echo "TEST 8: healthy ecs + down endpoint → worst-case degraded"
MULTI=$(cat "$FIXTURES/ecs_health_healthy.json" "$FIXTURES/endpoint_down.json")
OUT=$(echo "$MULTI" | python3 "$MERGE" --json; true)
assert_field "T8 overall_status" "$OUT" '["overall_status"]' "degraded"

# ── TEST 9: output is valid JSON ──────────────────────────────────────────
echo ""
echo "TEST 9: output is parseable JSON for each fixture"
for f in "$FIXTURES"/*.json; do
  name=$(basename "$f")
  out=$(python3 "$MERGE" --json < "$f" 2>/dev/null || true)
  if python3 "$JSON_EVAL" "True" <<<"$out" >/dev/null 2>&1; then
    pass "T9 valid JSON output for $name"
  else
    fail "T9 invalid JSON output for $name"
  fi
done

# ── summary ───────────────────────────────────────────────────────────────
echo ""
echo "────────────────────────────────────────"
echo "Results: $PASS passed, $FAIL failed"
echo "────────────────────────────────────────"
if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
exit 0
