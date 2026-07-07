---
name: aws-ecs-monitor
description: "AWS ECS health monitor — point-in-time checks of ECS services, ALB targets, SSL certs, and CloudWatch logs; emits ecs-health-v0 JSON."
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

### Quick health snapshot (one cluster)

```bash
scripts/ecs-health.sh --json my-cluster --region us-west-2
```

### Probe an endpoint

```bash
scripts/probe-endpoint.sh --json https://api.example.com/health
```

### SSL expiry check

```bash
scripts/ssl-check.sh --json api.example.com
```

### CloudWatch log diagnosis

```bash
ECS_CLUSTER=my-cluster scripts/cloudwatch-logs.sh diagnose --json --minutes 60
```

### Full merged report (pipe-through pattern)

```bash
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

- [references/health-thresholds.md](references/health-thresholds.md) — critical / degraded / healthy definitions
- [references/log-categorization.md](references/log-categorization.md) — error categories + ALB noise filter rules
- [references/ecs-health-v0.md](references/ecs-health-v0.md) — full schema contract

## Works well with

- `aws-alert-handler` — upstream: normalizes AWS security/alarm events
