---
name: aws-ecs-monitor
description: >
  Monitor AWS ECS service health, ALB target groups, SSL certificates, and
  CloudWatch logs. Emits a structured JSON report conforming to the
  ecs-health-v0 interface. Use when you need a point-in-time health snapshot
  of an ECS cluster, or before handing off to `aws-alert-handler` / incident
  triage workflows.
---

# AWS ECS Monitor

Health monitoring and log analysis for AWS ECS services. Checks services,
ALB targets, endpoints, SSL certificates, and CloudWatch logs — then merges
everything into one structured JSON report.

## Scope

Covers:
- ECS service desired-vs-running task counts via `aws ecs describe-services`
- ALB target group health via `aws elbv2 describe-target-health`
- HTTP endpoint liveness + response time via curl
- SSL certificate expiry via `openssl s_client`
- CloudWatch log categorization (errors, panics, OOM, 5xx, restarts) via
  `aws logs filter-log-events`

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
[`ecs-health-v0`](../interfaces/ecs-health-v0.md) envelope.

## Normalized output shape

Conforms to [`interfaces/ecs-health-v0`](../interfaces/ecs-health-v0.md).
Core top-level fields:

- `cluster`, `region`, `generated_at`
- `overall_status` — `healthy | degraded | critical`
- `services[]` — name, running, desired, status
- `targets[]` — target_group, healthy_count, unhealthy_count
- `endpoints[]` — url, http_status, response_time_ms
- `certs[]` — host, days_to_expiry, ok
- `logs` — errors_categorized{}, restart_events[], alb_noise_filtered_count
- `raw{}` — per-component raw outputs

## Exit codes

All scripts follow the same convention:

| Code | Meaning |
|------|---------|
| `0` | Success / healthy |
| `1` | Degraded or unhealthy (usable output still emitted) |
| `2` | Script error — missing config or AWS call failed |
| `3` | Missing required dependency (`aws`, `curl`, or `openssl`) |

`merge-health-report.py` exits `0` (healthy), `1` (degraded/critical), or
`2` (parse error — no valid blobs received).

## Scripts

| Script | What it does |
|--------|-------------|
| `scripts/ecs-health.sh` | ECS service status + ALB target health |
| `scripts/probe-endpoint.sh` | HTTP liveness + response-time probe |
| `scripts/ssl-check.sh` | SSL certificate expiry via openssl |
| `scripts/cloudwatch-logs.sh` | CloudWatch log pull, categorization, restart detection |
| `scripts/merge-health-report.py` | Merge per-component JSON blobs → ecs-health-v0 envelope |

## IAM permissions required

- `ecs:ListServices`, `ecs:DescribeServices`
- `elasticloadbalancing:DescribeTargetGroups`, `elasticloadbalancing:DescribeTargetHealth`
- `logs:FilterLogEvents`, `logs:DescribeLogGroups`

## References

- [references/health-thresholds.md](references/health-thresholds.md) — critical / degraded / healthy definitions
- [references/log-categorization.md](references/log-categorization.md) — error categories + ALB noise filter rules
- [interfaces/ecs-health-v0](../interfaces/ecs-health-v0.md) — full schema contract

## Works well with

- [`aws-alert-handler`](../aws-alert-handler/) — upstream: normalizes AWS security/alarm events
- Future: `incident-triage` — recommended downstream for full triage workflow once integrated
