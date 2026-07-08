#!/usr/bin/env bash
# test_lobster_safe_run.sh — unit tests for lobster-safe-run.sh exit contract
#
# Tests:
#   (b) exit 0 from wrapped command → lobster-safe-run exits 0
#       exit 1 from wrapped command → lobster-safe-run exits 0  (absorbed)
#       exit 2 from wrapped command → lobster-safe-run exits 2  (propagated)
#       exit 5 from wrapped command → lobster-safe-run exits 5  (propagated)
#
# Run: bash tests/test_lobster_safe_run.sh
# Exit: 0 if all pass, 1 if any fail.

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SAFE_RUN="$REPO_ROOT/structured-pr-review/scripts/lobster-safe-run.sh"

PASS=0
FAIL=0

_assert_exit() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$actual" -eq "$expected" ]]; then
    echo "  PASS: $desc (exit $actual)"
    (( PASS++ )) || true
  else
    echo "  FAIL: $desc — expected exit $expected, got $actual"
    (( FAIL++ )) || true
  fi
}

echo "--- lobster-safe-run.sh exit contract tests ---"

# Wrapped command exits 0 → safe-run exits 0
bash "$SAFE_RUN" bash -c 'exit 0'; rc=$?
_assert_exit "exit 0 passes through as 0" 0 $rc

# Wrapped command exits 1 → safe-run exits 0 (absorbed)
bash "$SAFE_RUN" bash -c 'exit 1'; rc=$?
_assert_exit "exit 1 absorbed → 0" 0 $rc

# Wrapped command exits 2 → safe-run exits 2 (propagated)
bash "$SAFE_RUN" bash -c 'exit 2'; rc=$?
_assert_exit "exit 2 propagated" 2 $rc

# Wrapped command exits 5 → safe-run exits 5 (propagated)
bash "$SAFE_RUN" bash -c 'exit 5'; rc=$?
_assert_exit "exit 5 propagated" 5 $rc

# Missing command → non-zero propagated (≥2)
bash "$SAFE_RUN" _this_command_does_not_exist_xyz 2>/dev/null; rc=$?
if [[ $rc -ge 2 ]]; then
  echo "  PASS: missing command propagates exit ≥2 (got $rc)"
  (( PASS++ )) || true
else
  echo "  FAIL: missing command should propagate exit ≥2, got $rc"
  (( FAIL++ )) || true
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
