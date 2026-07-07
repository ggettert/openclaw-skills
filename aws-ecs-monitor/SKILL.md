---
name: aws-ecs-monitor
description: "AWS ECS health monitor — ECS services, ALB targets, SSL certs, CloudWatch logs; ecs-health-v0 JSON; optional Lobster orchestration."
---

# AWS ECS Monitor

Health monitoring and log analysis for AWS ECS services. Checks services,
ALB targets, endpoints, SSL certificates, and CloudWatch logs — then merges
everything into one structured JSON report.

## Scope

Covers:
- ECS service desired-vs-running task counts
- ALB target group health
- HTTP endpoint liveness + response time
- SSL certificate expiry
- CloudWatch log categorization (errors, panics, OOM, 5xx, restarts)

Does *not* cover custom Slack alerts, Cost Anomaly findings, or non-ECS
workloads. See [references/health-thresholds.md](references/health-thresholds.md)
for what "critical / degraded / healthy" mean per resource type.

## Usage

### Preferred: auto-detecting orchestrator

`run-health-check.sh` uses the Lobster workflow when `lobster` is on PATH (or
`npx @clawdbot/lobster` is available) and falls back to the direct pipe-through
pattern transparently:

```bash
scripts/run-health-check.sh my-cluster --region us-west-2

# With optional checks
scripts/run-health-check.sh my-cluster --region us-west-2 \
  --endpoint https://api.example.com/health \
  --ssl-host api.example.com --minutes 60

# Force direct path (no Lobster)
scripts/run-health-check.sh my-cluster --no-lobster
```

### Lobster path (explicit)

```bash
lobster run --file scripts/ecs-health-workflow.lobster \
  --args-json '{"cluster":"my-cluster","region":"us-west-2"}'

# Dry-run (no AWS calls, validate plan only)
lobster run --dry-run --file scripts/ecs-health-workflow.lobster \
  --args-json '{"cluster":"my-cluster"}'
```

See [references/lobster-integration.md](references/lobster-integration.md) for
full args reference, tool-mode usage, and Lobster install instructions.

### Direct fallback path (no Lobster required)

```bash
# Quick health snapshot
scripts/ecs-health.sh --json my-cluster --region us-west-2

# Probe an endpoint
scripts/probe-endpoint.sh --json https://api.example.com/health

# SSL expiry check
scripts/ssl-check.sh --json api.example.com

# CloudWatch log diagnosis
ECS_CLUSTER=my-cluster scripts/cloudwatch-logs.sh diagnose --json --minutes 60

# Full merged report (pipe-through pattern)
{
  scripts/ecs-health.sh --json my-cluster --region us-west-2
  scripts/probe-endpoint.sh --json https://api.example.com/health
  scripts/ssl-check.sh --json api.example.com
  ECS_CLUSTER=my-cluster scripts/cloudwatch-logs.sh diagnose --json --minutes 30
} | scripts/merge-health-report.py --json
```

Each script writes one JSON blob to stdout. `merge-health-report.py` reads
all blobs (one per line or newline-separated) and emits a single
[`ecs-health-v0`](references/ecs-health-v0.md) envelope.

## Output

Conforms to [`references/ecs-health-v0`](references/ecs-health-v0.md) — full schema and field reference there.

## Exit codes

All scripts follow the same convention:

- `0` — Success / healthy
- `1` — Degraded or unhealthy (usable output still emitted)
- `2` — Script error — missing config or AWS call failed
- `3` — Missing required dependency (`aws`, `curl`, or `openssl`)

`merge-health-report.py` exits `0` (healthy), `1` (degraded/critical), or
`2` (parse error — no valid blobs received).

## Scripts

- `scripts/run-health-check.sh` — Orchestrator: Lobster if available, direct fallback otherwise
- `scripts/ecs-health-workflow.lobster` — Lobster workflow (5 steps: ecs, cloudwatch, probe, ssl, merge)
- `scripts/lobster-safe-run.sh` — Exit-code wrapper so degraded (exit 1) steps don't abort Lobster
- `scripts/ecs-health.sh` — ECS service status + ALB target health
- `scripts/probe-endpoint.sh` — HTTP liveness + response-time probe
- `scripts/ssl-check.sh` — SSL certificate expiry via openssl
- `scripts/cloudwatch-logs.sh` — CloudWatch log pull, categorization, restart detection
- `scripts/merge-health-report.py` — Merge per-component JSON blobs → ecs-health-v0 envelope

## IAM permissions required

- `ecs:ListServices`, `ecs:DescribeServices`
- `elasticloadbalancing:DescribeTargetGroups`, `elasticloadbalancing:DescribeTargetHealth`
- `logs:FilterLogEvents`, `logs:DescribeLogGroups`

## References

- [references/lobster-integration.md](references/lobster-integration.md) — Lobster path usage, args, workflow steps, install
- [references/health-thresholds.md](references/health-thresholds.md) — critical / degraded / healthy definitions
- [references/log-categorization.md](references/log-categorization.md) — error categories + ALB noise filter rules
- [references/ecs-health-v0.md](references/ecs-health-v0.md) — full schema contract

## Works well with

- `aws-alert-handler` — upstream: normalizes AWS security/alarm events
