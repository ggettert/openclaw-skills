# ecs-health-workflow.lobster — Lobster-orchestrated ECS health check
#
# Runs ecs-health, cloudwatch-logs, and optionally probe-endpoint / ssl-check
# in sequence, then merges all component blobs into one ecs-health-v0 report.
#
# Run from the skill root directory:
#
#   lobster run --file scripts/ecs-health-workflow.lobster \
#     --args-json '{"cluster":"my-cluster","region":"us-west-2"}'
#
# With optional endpoint + SSL check:
#
#   lobster run --file scripts/ecs-health-workflow.lobster \
#     --args-json '{"cluster":"prod","region":"us-west-2",
#                   "endpoint":"https://api.example.com/health",
#                   "ssl_host":"api.example.com","minutes":60}'
#
# Tool-mode output (for agent integration):
#
#   lobster run --mode tool --file scripts/ecs-health-workflow.lobster \
#     --args-json '{"cluster":"my-cluster"}'
#
# Dry-run (no AWS calls, validate plan only):
#
#   lobster run --dry-run --file scripts/ecs-health-workflow.lobster \
#     --args-json '{"cluster":"my-cluster"}'
#
# NOTE: scripts must be executable and available relative to cwd.
#       All health scripts may exit non-zero on degraded/unhealthy status;
#       lobster-safe-run.sh wraps them so the workflow continues to merge.

name: ecs-health-workflow

args:
  cluster:
    type: string
    description: "ECS cluster name"
  region:
    type: string
    default: us-east-1
    description: "AWS region"
  endpoint:
    type: string
    default: ""
    description: "HTTP endpoint to probe — omit or leave empty to skip"
  ssl_host:
    type: string
    default: ""
    description: "Hostname for SSL cert check — omit or leave empty to skip"
  minutes:
    type: integer
    default: 30
    description: "CloudWatch lookback window in minutes"

steps:
  # Step 1: ECS service status + ALB target group health
  # Exit 1 (degraded) is captured by lobster-safe-run.sh so the workflow continues.
  - id: ecs_check
    command: >-
      scripts/lobster-safe-run.sh
      scripts/ecs-health.sh --json "$LOBSTER_ARG_CLUSTER" --region "$LOBSTER_ARG_REGION"

  # Step 2: CloudWatch log diagnosis
  - id: cloudwatch_check
    command: >-
      ECS_CLUSTER="$LOBSTER_ARG_CLUSTER" ECS_REGION="$LOBSTER_ARG_REGION"
      scripts/lobster-safe-run.sh
      scripts/cloudwatch-logs.sh diagnose --json --minutes "$LOBSTER_ARG_MINUTES"

  # Step 3: HTTP endpoint liveness probe (skipped if $endpoint is empty)
  - id: probe_check
    command: >-
      [ -n "$LOBSTER_ARG_ENDPOINT" ]
      && scripts/lobster-safe-run.sh scripts/probe-endpoint.sh --json "$LOBSTER_ARG_ENDPOINT"
      || echo '{}'

  # Step 4: SSL certificate expiry check (skipped if $ssl_host is empty)
  - id: ssl_check
    command: >-
      [ -n "$LOBSTER_ARG_SSL_HOST" ]
      && scripts/lobster-safe-run.sh scripts/ssl-check.sh --json "$LOBSTER_ARG_SSL_HOST"
      || echo '{}'

  # Step 5: Merge all component blobs into one ecs-health-v0 envelope.
  # Unknown/empty blobs ({}) are silently ignored by merge-health-report.py.
  # Wrapped with lobster-safe-run.sh so that a degraded/critical result
  # (rc=1 from merge-health-report.py) does NOT abort the Lobster workflow.
  # run-health-check.sh captures this step's stdout and translates the
  # overall_status field into the appropriate health exit code itself.
  - id: merge
    command: "scripts/lobster-safe-run.sh scripts/merge-health-report.py --json"
    stdin: "$ecs_check.stdout\n$cloudwatch_check.stdout\n$probe_check.stdout\n$ssl_check.stdout"
