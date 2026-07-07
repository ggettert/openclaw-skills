# ECS Health Report — v0

Shared JSON shape for structured ECS cluster health snapshots. Produced by
[`aws-ecs-monitor`](../aws-ecs-monitor/) and consumed by downstream skills
that act on health state (alerting, incident triage, routing).

*Version stability:* v0 is **pre-stable**. Fields may change as more
producers and consumers emerge. When the shape stabilizes, the version will
bump to v1 and breaking changes will require a new version.

---

## Schema

```json
{
  "cluster":        "my-cluster",
  "region":         "us-west-2",
  "generated_at":   "2026-07-07T18:00:00Z",
  "overall_status": "healthy | degraded | critical",
  "services": [
    {
      "name":    "my-api",
      "running": 3,
      "desired": 3,
      "status":  "ACTIVE",
      "health":  "healthy | degraded | unhealthy | critical | scaled_down"
    }
  ],
  "targets": [
    {
      "target_group":    "my-api-tg",
      "healthy_count":   3,
      "unhealthy_count": 0,
      "health":          "healthy | degraded | empty | error"
    }
  ],
  "endpoints": [
    {
      "url":              "https://api.example.com/health",
      "http_status":      200,
      "response_time_ms": 42,
      "ok":               true
    }
  ],
  "certs": [
    {
      "host":           "api.example.com",
      "days_to_expiry": 87,
      "ok":             true
    }
  ],
  "logs": {
    "errors_categorized": {
      "panic":    0,
      "fatal":    0,
      "oom":      0,
      "timeout":  2,
      "http_5xx": 5
    },
    "restart_events": [
      {
        "timestamp": "2026-07-07T17:45:01Z",
        "kind":      "shutdown",
        "message":   "Shutting down gracefully...",
        "service":   "my-api"
      }
    ],
    "alb_noise_filtered_count": 180
  },
  "raw": { "...": "..." }
}
```

## Field reference

### Top-level

| Field | Type | Required | Description |
|---|---|---|---|
| `cluster` | string | yes | ECS cluster name. |
| `region` | string | yes | AWS region code (e.g. `us-west-2`). |
| `generated_at` | string (ISO-8601) | yes | UTC timestamp when the report was produced. |
| `overall_status` | string enum | yes | Worst-case roll-up across all components. One of `healthy`, `degraded`, `critical`. See [health-thresholds](../aws-ecs-monitor/references/health-thresholds.md) for the roll-up policy. |
| `services` | array | yes (may be empty) | Per-service ECS task counts and health. |
| `targets` | array | yes (may be empty) | ALB target group health. |
| `endpoints` | array | yes (may be empty) | HTTP endpoint probe results. |
| `certs` | array | yes (may be empty) | SSL certificate expiry results. |
| `logs` | object | yes | CloudWatch log summary. |
| `raw` | object | yes | Original per-component outputs, keyed by component name. Consumers can dig in for fields this contract doesn't surface. |

### `services[]` items

| Field | Type | Required | Description |
|---|---|---|---|
| `name` | string | yes | ECS service name (short name, not ARN). |
| `running` | integer | yes | Number of running tasks. |
| `desired` | integer | yes | Number of desired tasks. |
| `status` | string | yes | ECS service status string (e.g. `ACTIVE`, `DRAINING`). |
| `health` | string enum | yes | `healthy`, `degraded`, `unhealthy`, `critical`, or `scaled_down`. |

### `targets[]` items

| Field | Type | Required | Description |
|---|---|---|---|
| `target_group` | string | yes | Target group name. |
| `healthy_count` | integer | yes | Number of healthy registered targets. |
| `unhealthy_count` | integer | yes | Number of unhealthy registered targets. |
| `health` | string enum | yes | Aggregated target group health. `healthy` — all targets passing ALB health checks; `degraded` — one or more targets failing health checks; `empty` — target group has no registered targets (no healthy targets serving traffic; counts as at least `degraded` in any roll-up); `error` — AWS API call failed and target health is unknown (also counts as at least `degraded`). |

### `endpoints[]` items

| Field | Type | Required | Description |
|---|---|---|---|
| `url` | string | yes | Probed URL. |
| `http_status` | integer | yes | HTTP response code. `0` if unreachable. |
| `response_time_ms` | integer | yes | Round-trip time in milliseconds. |
| `ok` | boolean | yes | `true` if reachable and not `5xx`. |

### `certs[]` items

| Field | Type | Required | Description |
|---|---|---|---|
| `host` | string | yes | Hostname that was checked. |
| `days_to_expiry` | integer or null | yes | Days until the certificate expires. `null` if the cert could not be retrieved. Negative means already expired. |
| `ok` | boolean | yes | `true` if cert is valid and `days_to_expiry >= 30`. |

### `logs` object

| Field | Type | Required | Description |
|---|---|---|---|
| `errors_categorized` | object | yes | Map of error category → count. Only non-zero categories are included. Categories: `panic`, `fatal`, `oom`, `timeout`, `connection_error`, `http_5xx`, `python_traceback`, `exception`, `auth_error`, `structured_error`, `error`. Full definitions: [log-categorization.md](../aws-ecs-monitor/references/log-categorization.md). |
| `restart_events` | array | yes (may be empty) | Detected container startup/shutdown events. Each item has `timestamp` (ISO-8601), `kind` (`startup`\|`shutdown`), `message` (string, ≤200 chars), and `service` (string). |
| `alb_noise_filtered_count` | integer | yes | Number of ALB health-check log lines excluded from error counts. |

### `raw` object

Keyed by component type. Expected keys from `merge-health-report.py`:

| Key | Contents |
|-----|----------|
| `ecs_health` | Raw output from `ecs-health.sh --json` |
| `endpoint` | Raw output from `probe-endpoint.sh --json` |
| `cert` | Raw output from `ssl-check.sh --json` |
| `log_diagnose` | Raw output from `cloudwatch-logs.sh diagnose --json` |

Consumers should tolerate unknown `raw` keys.

## Producers

- [`aws-ecs-monitor`](../aws-ecs-monitor/) — `scripts/merge-health-report.py`
  merges per-component blobs into this shape

## Consumers (intended)

- Future: `incident-triage` — structured triage workflow
- Future: custom alerting, severity-threshold filtering, on-call routing

## Versioning policy

- *v0* (current): pre-stable. Breaking changes allowed with clear notice.
  Consumers should treat this as a moving target.
- *v1* (future): stabilized contract. Breaking changes require v2.

When producer and consumer reference different versions, both should be
listed in their respective SKILL.md "interfaces" section so operators
know what's compatible.

## Examples

### Healthy cluster

```json
{
  "cluster":        "prod-cluster",
  "region":         "us-west-2",
  "generated_at":   "2026-07-07T18:00:00Z",
  "overall_status": "healthy",
  "services": [
    {"name": "api",     "running": 3, "desired": 3, "status": "ACTIVE", "health": "healthy"},
    {"name": "worker",  "running": 2, "desired": 2, "status": "ACTIVE", "health": "healthy"}
  ],
  "targets": [
    {"target_group": "api-tg", "healthy_count": 3, "unhealthy_count": 0, "health": "healthy"}
  ],
  "endpoints": [
    {"url": "https://api.example.com/health", "http_status": 200, "response_time_ms": 38, "ok": true}
  ],
  "certs": [
    {"host": "api.example.com", "days_to_expiry": 87, "ok": true}
  ],
  "logs": {
    "errors_categorized": {},
    "restart_events": [],
    "alb_noise_filtered_count": 243
  },
  "raw": {}
}
```

### Degraded cluster (task count mismatch + slow endpoint)

```json
{
  "cluster":        "prod-cluster",
  "region":         "us-west-2",
  "generated_at":   "2026-07-07T18:05:00Z",
  "overall_status": "degraded",
  "services": [
    {"name": "api",    "running": 1, "desired": 3, "status": "ACTIVE", "health": "degraded"},
    {"name": "worker", "running": 2, "desired": 2, "status": "ACTIVE", "health": "healthy"}
  ],
  "targets": [
    {"target_group": "api-tg", "healthy_count": 1, "unhealthy_count": 2, "health": "degraded"}
  ],
  "endpoints": [
    {"url": "https://api.example.com/health", "http_status": 200, "response_time_ms": 3200, "ok": true}
  ],
  "certs": [
    {"host": "api.example.com", "days_to_expiry": 87, "ok": true}
  ],
  "logs": {
    "errors_categorized": {"timeout": 12, "http_5xx": 4},
    "restart_events": [
      {"timestamp": "2026-07-07T17:58:12Z", "kind": "shutdown", "message": "Shutting down gracefully...", "service": "api"},
      {"timestamp": "2026-07-07T17:58:15Z", "kind": "startup",  "message": "Starting api server on :8080", "service": "api"}
    ],
    "alb_noise_filtered_count": 180
  },
  "raw": {}
}
```

### Critical cluster (OOM crash loop)

```json
{
  "cluster":        "prod-cluster",
  "region":         "us-west-2",
  "generated_at":   "2026-07-07T18:10:00Z",
  "overall_status": "critical",
  "services": [
    {"name": "api",    "running": 0, "desired": 3, "status": "ACTIVE", "health": "critical"},
    {"name": "worker", "running": 2, "desired": 2, "status": "ACTIVE", "health": "healthy"}
  ],
  "targets": [
    {"target_group": "api-tg", "healthy_count": 0, "unhealthy_count": 3, "health": "degraded"}
  ],
  "endpoints": [
    {"url": "https://api.example.com/health", "http_status": 0, "response_time_ms": 10001, "ok": false}
  ],
  "certs": [
    {"host": "api.example.com", "days_to_expiry": 87, "ok": true}
  ],
  "logs": {
    "errors_categorized": {"oom": 3, "panic": 3, "http_5xx": 47},
    "restart_events": [
      {"timestamp": "2026-07-07T18:02:00Z", "kind": "shutdown", "message": "OOMKilled", "service": "api"},
      {"timestamp": "2026-07-07T18:02:04Z", "kind": "startup",  "message": "Starting api server on :8080", "service": "api"},
      {"timestamp": "2026-07-07T18:04:12Z", "kind": "shutdown", "message": "OOMKilled", "service": "api"}
    ],
    "alb_noise_filtered_count": 12
  },
  "raw": {}
}
```
