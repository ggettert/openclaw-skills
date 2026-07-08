#!/usr/bin/env bash
# run-tests.sh — fixture-based tests for aws-alert-handler parsers.
#
# Tests parser behavior against known JSON inputs. Exercises all three
# format-specific parsers (ASFF, CloudWatch, Inspector v2) through the
# unified parse-alert.sh entry point, as well as SNS envelope handling,
# skip sentinel logic, and error cases.
#
# Dependencies: bash 4+, jq
# Exit: 0 if all tests pass, 1 if any fail.
#
# Usage:
#   bash tests/run-tests.sh          # from skill root
#   ./tests/run-tests.sh             # from skill root (if executable)

set -uo pipefail
# Note: -e intentionally omitted — we assert on non-zero exits in several tests.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
FIXTURES_DIR="${SCRIPT_DIR}/fixtures"
PARSE="${SKILL_DIR}/scripts/parse-alert.sh"

# ── colors (only when stdout is a terminal) ────────────────────────────────────
if [ -t 1 ]; then
  RED='\033[0;31m'; GREEN='\033[0;32m'; BOLD='\033[1m'; RESET='\033[0m'
else
  RED=''; GREEN=''; BOLD=''; RESET=''
fi

pass=0
fail=0

_pass() { printf "${GREEN}✓${RESET} %s\n" "$1"; (( pass++ )) || true; }
_fail() { printf "${RED}✗${RESET} %s\n    → %s\n" "$1" "$2"; (( fail++ )) || true; }

# check_exit <test-name> <fixture-filename> <expected-exit>
#   Runs the fixture through parse-alert.sh and asserts the exit code.
check_exit() {
  local name="$1" fixture="$2" expected="$3"
  local actual=0
  bash "$PARSE" < "${FIXTURES_DIR}/${fixture}" >/dev/null 2>&1 || actual=$?
  if [ "$actual" -eq "$expected" ]; then
    _pass "$name (exit $expected)"
  else
    _fail "$name" "expected exit $expected, got exit $actual"
  fi
}

# check_field <test-name> <fixture-filename> <jq-expression> <expected-string>
#   Runs the fixture through parse-alert.sh (tolerates exit 0 or 10),
#   extracts a field with jq, and asserts the string value.
check_field() {
  local name="$1" fixture="$2" jq_expr="$3" expected="$4"
  local output actual exit_code=0
  output=$(bash "$PARSE" < "${FIXTURES_DIR}/${fixture}" 2>/dev/null) || exit_code=$?
  # exit 10 is a valid skip-sentinel result (stdout is JSON)
  if [ "$exit_code" -ne 0 ] && [ "$exit_code" -ne 10 ]; then
    _fail "$name" "parse-alert.sh exited $exit_code (expected 0 or 10)"
    return
  fi
  actual=$(printf '%s' "$output" | jq -r "$jq_expr" 2>/dev/null) \
    || { _fail "$name" "jq expression failed: $jq_expr"; return; }
  if [ "$actual" = "$expected" ]; then
    _pass "$name"
  else
    _fail "$name" "expected '$expected', got '$actual'"
  fi
}

# ── prerequisite check ─────────────────────────────────────────────────────────
if ! command -v jq >/dev/null 2>&1; then
  echo "run-tests.sh: jq is required but not installed" >&2
  exit 1
fi

printf "\n${BOLD}aws-alert-handler parser tests${RESET}\n\n"

# ── ASFF / Security Hub ────────────────────────────────────────────────────────
echo "ASFF / Security Hub"

check_field \
  "single ASFF finding: source=security-hub" \
  "asff-guardduty.json" ".source" "security-hub"

check_field \
  "single ASFF finding: source_subtype=guardduty (from ProductArn)" \
  "asff-guardduty.json" ".source_subtype" "guardduty"

check_field \
  "single ASFF finding: severity from Label" \
  "asff-guardduty.json" ".severity" "HIGH"

check_field \
  "single ASFF finding: account_id" \
  "asff-guardduty.json" ".account_id" "123456789012"

check_field \
  "single ASFF finding: region" \
  "asff-guardduty.json" ".region" "us-west-2"

check_field \
  "single ASFF finding: state=ACTIVE" \
  "asff-guardduty.json" ".state" "ACTIVE"

check_field \
  "single ASFF finding: resource_ids non-empty array" \
  "asff-guardduty.json" ".resource_ids | length" "1"

check_field \
  "single ASFF finding: raw field preserved" \
  "asff-guardduty.json" ".raw | type" "object"

check_field \
  "ASFF Findings envelope: first finding extracted" \
  "asff-findings-envelope.json" ".source" "security-hub"

check_field \
  "ASFF Findings envelope: account_id from envelope" \
  "asff-findings-envelope.json" ".account_id" "999888777666"

check_field \
  "ASFF Findings envelope: severity MEDIUM" \
  "asff-findings-envelope.json" ".severity" "MEDIUM"

check_field \
  "ASFF severity fallback to Normalized=90 → CRITICAL" \
  "asff-severity-normalized.json" ".severity" "CRITICAL"

check_exit \
  "ASFF missing AwsAccountId: exit 3 (required field)" \
  "asff-missing-account.json" "3"

# ── SNS envelope ───────────────────────────────────────────────────────────────
echo ""
echo "SNS envelope handling"

check_field \
  "SNS-wrapped ASFF: unwrapped and parsed" \
  "sns-wrapped-asff.json" ".source" "security-hub"

check_field \
  "SNS-wrapped ASFF: account_id preserved after unwrap" \
  "sns-wrapped-asff.json" ".account_id" "123456789012"

check_exit \
  "SNS SubscriptionConfirmation: exit 4" \
  "sns-subscription-confirmation.json" "4"

# ── CloudWatch Alarms ──────────────────────────────────────────────────────────
echo ""
echo "CloudWatch Alarms"

check_field \
  "CloudWatch EventBridge: source=cloudwatch-alarm" \
  "cloudwatch-eventbridge.json" ".source" "cloudwatch-alarm"

check_field \
  "CloudWatch EventBridge: severity=INFORMATIONAL (no inline severity)" \
  "cloudwatch-eventbridge.json" ".severity" "INFORMATIONAL"

check_field \
  "CloudWatch EventBridge: state=ALARM" \
  "cloudwatch-eventbridge.json" ".state" "ALARM"

check_field \
  "CloudWatch EventBridge: account_id" \
  "cloudwatch-eventbridge.json" ".account_id" "123456789012"

check_field \
  "CloudWatch EventBridge: region" \
  "cloudwatch-eventbridge.json" ".region" "us-west-2"

check_field \
  "CloudWatch EventBridge: title contains alarm name" \
  "cloudwatch-eventbridge.json" '.title | contains("prod-api-5xx-critical")' "true"

check_field \
  "CloudWatch SNS-direct: source=cloudwatch-alarm" \
  "cloudwatch-sns-direct.json" ".source" "cloudwatch-alarm"

check_field \
  "CloudWatch SNS-direct: region mapped from friendly name" \
  "cloudwatch-sns-direct.json" ".region" "us-west-2"

check_field \
  "CloudWatch SNS-direct: state=ALARM" \
  "cloudwatch-sns-direct.json" ".state" "ALARM"

check_field \
  "CloudWatch SNS-direct: resource_ids built from ARN" \
  "cloudwatch-sns-direct.json" '.resource_ids[0] | startswith("arn:aws:cloudwatch:")' "true"

check_exit \
  "CloudWatch TargetTracking skip: exit 10" \
  "cloudwatch-skip-target-tracking.json" "10"

check_field \
  "CloudWatch TargetTracking skip: stdout is skip sentinel" \
  "cloudwatch-skip-target-tracking.json" ".skip" "non-incident-alarm"

check_field \
  "CloudWatch TargetTracking skip: reason identifies pattern" \
  "cloudwatch-skip-target-tracking.json" ".reason" "ecs-target-tracking-autoscaling"

check_exit \
  "CloudWatch Synthetics skip: exit 10" \
  "cloudwatch-skip-synthetics.json" "10"

check_field \
  "CloudWatch Synthetics skip: reason identifies pattern" \
  "cloudwatch-skip-synthetics.json" ".reason" "synthetics-canary-state-change"

# ── Inspector v2 ───────────────────────────────────────────────────────────────
echo ""
echo "Inspector v2"

check_field \
  "Inspector2 EventBridge: source=inspector2" \
  "inspector2-eventbridge.json" ".source" "inspector2"

check_field \
  "Inspector2 EventBridge: source_subtype from type (lowercased, hyphenated)" \
  "inspector2-eventbridge.json" ".source_subtype" "package-vulnerability"

check_field \
  "Inspector2 EventBridge: severity HIGH" \
  "inspector2-eventbridge.json" ".severity" "HIGH"

check_field \
  "Inspector2 EventBridge: account_id" \
  "inspector2-eventbridge.json" ".account_id" "123456789012"

check_field \
  "Inspector2 EventBridge: region from finding resource" \
  "inspector2-eventbridge.json" ".region" "us-west-2"

check_field \
  "Inspector2 EventBridge: state=ACTIVE" \
  "inspector2-eventbridge.json" ".state" "ACTIVE"

check_field \
  "Inspector2 EventBridge: inspector_score present and numeric" \
  "inspector2-eventbridge.json" ".inspector_score | type" "number"

check_field \
  "Inspector2 EventBridge: inspector_score value" \
  "inspector2-eventbridge.json" ".inspector_score" "8.1"

check_field \
  "Inspector2 SUPPRESSED: state mapped to RESOLVED" \
  "inspector2-suppressed.json" ".state" "RESOLVED"

check_field \
  "Inspector2 SUPPRESSED: source=inspector2" \
  "inspector2-suppressed.json" ".source" "inspector2"

check_field \
  "Inspector2 SUPPRESSED: severity MEDIUM" \
  "inspector2-suppressed.json" ".severity" "MEDIUM"

# ── Error / unknown format ─────────────────────────────────────────────────────
echo ""
echo "Error cases"

check_exit \
  "Unknown format: exit 2" \
  "unknown-format.json" "2"

# ── Summary ────────────────────────────────────────────────────────────────────
echo ""
total=$(( pass + fail ))
printf "${BOLD}Results: %d/%d passed${RESET}" "$pass" "$total"
if [ "$fail" -gt 0 ]; then
  printf " — ${RED}%d failed${RESET}\n" "$fail"
  exit 1
else
  printf " — ${GREEN}all passed${RESET}\n"
fi
