#!/usr/bin/env bash
# lobster-safe-run.sh — run a command and always exit 0
#
# Lobster workflow steps abort the pipeline on any non-zero exit code.
# ECS health scripts return exit 1 for "degraded" and exit 2 for errors,
# both of which carry useful JSON output on stdout.
#
# Wrap each script call with this helper so Lobster captures the output
# regardless of health status; the merged report handles overall rollup.
#
# Usage (in ecs-health-workflow.lobster step commands):
#   scripts/lobster-safe-run.sh scripts/ecs-health.sh --json "$LOBSTER_ARG_CLUSTER"
#
# Exit code:
#   Always 0. The wrapped command's stdout/stderr pass through unchanged.

set -o pipefail

"$@"
exit 0
