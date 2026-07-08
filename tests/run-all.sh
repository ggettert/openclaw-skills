#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

bash "$ROOT/tests/aws-alert-handler/run-tests.sh"
bash "$ROOT/tests/aws-ecs-monitor/run.sh"
bash "$ROOT/tests/structured-pr-review/run.sh"
