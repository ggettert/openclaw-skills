#!/usr/bin/env bash
# lobster-safe-run.sh — run a command and absorb exit 1 (health-degraded signal)
#
# Lobster workflow steps abort the pipeline on any non-zero exit code.
# ECS health scripts return exit 1 for "degraded" (an expected health signal
# that carries useful JSON on stdout) and exit ≥2 for real errors (missing
# deps, AWS auth failures, etc.).
#
# This wrapper absorbs only exit 1 so Lobster captures degraded-status JSON
# and continues to the merge step; exit ≥2 propagates so genuine errors still
# fail the workflow and are not silently swallowed.
#
# Usage (in ecs-health-workflow.lobster step commands):
#   scripts/lobster-safe-run.sh scripts/ecs-health.sh --json "$LOBSTER_ARG_CLUSTER"
#
# Exit codes:
#   0  — wrapped command exited 0 (healthy) or 1 (degraded — absorbed)
#   2+ — wrapped command exited ≥2; passed through unchanged

set -o pipefail

"$@"
_RC=$?
# Absorb exit 1 (degraded/unhealthy — expected, JSON result on stdout).
# Propagate exit ≥2 (real errors) so Lobster aborts the workflow.
[[ $_RC -le 1 ]] && exit 0 || exit $_RC
