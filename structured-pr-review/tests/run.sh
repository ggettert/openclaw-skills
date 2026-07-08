#!/usr/bin/env bash
# run.sh — run all structured-pr-review fixture tests
#
# Usage: bash tests/run.sh
# Exit:  0 if all tests pass, 1 if any fail.

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PASS=0
FAIL=0

echo "=============================="
echo " structured-pr-review tests"
echo "=============================="
echo ""

# --------------------------------------------------------------------------
# Helper
# --------------------------------------------------------------------------
_run_test() {
  local label="$1"; shift
  echo "--- $label ---"
  if "$@"; then
    echo "  → PASS"
    (( PASS++ )) || true
  else
    echo "  → FAIL (exit $?)"
    (( FAIL++ )) || true
  fi
  echo ""
}

# --------------------------------------------------------------------------
# (a) merge-pr-context.py — present vs missing blobs
# --------------------------------------------------------------------------
_run_test "merge-pr-context: all blobs / partial / no-pr-blob / debug mode" \
  python3 "$SCRIPT_DIR/test_merge_pr_context.py" -v

# --------------------------------------------------------------------------
# (b) lobster-safe-run.sh exit contract
# --------------------------------------------------------------------------
_run_test "lobster-safe-run: exit contract (absorb 1, propagate ≥2)" \
  bash "$SCRIPT_DIR/test_lobster_safe_run.sh"

# --------------------------------------------------------------------------
# (c) fetch-ci.sh Python logic — emits JSON on soft exit 1
# --------------------------------------------------------------------------
_run_test "fetch-ci: python logic emits JSON even on exit 1" \
  python3 "$SCRIPT_DIR/test_fetch_ci_soft_exit.py" -v

# --------------------------------------------------------------------------
# Summary
# --------------------------------------------------------------------------
echo "=============================="
echo "  $PASS suite(s) passed, $FAIL suite(s) failed"
echo "=============================="

[[ $FAIL -eq 0 ]]
