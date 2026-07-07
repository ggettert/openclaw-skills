# Health Thresholds

Status definitions used by `ecs-health.sh` and `merge-health-report.py`
when computing `overall_status` in an [`ecs-health-v0`](../../interfaces/ecs-health-v0.md)
envelope.

---

## ECS Services

| Status | Condition |
|--------|-----------|
| `healthy` | `runningCount == desiredCount`, service status `ACTIVE` |
| `scaled_down` | `desiredCount == 0`, service status `ACTIVE` — informational only, not an error |
| `degraded` | `runningCount < desiredCount` (some tasks running, some not) |
| `unhealthy` | Service status not `ACTIVE`, or `desiredCount == 0` but status not `ACTIVE` |
| `critical` | AWS reported a `failures[]` entry for the service |

## ALB Target Groups

| Status | Condition |
|--------|-----------|
| `healthy` | All registered targets in `healthy` state |
| `empty` | No registered targets (target group exists but nothing is registered) — informational |
| `degraded` | One or more targets in `unhealthy`, `draining`, `initial`, or `unused` state |
| `error` | AWS API call to `describe-target-health` failed |

## HTTP Endpoints (`probe-endpoint.sh`)

| Status | Condition |
|--------|-----------|
| `ok` (`"ok": true`) | HTTP response received; status code is not `5xx` and not `000` (unreachable) |
| `fail` (`"ok": false`) | Connection timed out (`000`), or server returned `5xx` |

Response-time guidance (informational — not used to determine status):

| Range | Label |
|-------|-------|
| < 200 ms | Fast |
| 200–1000 ms | Acceptable |
| 1–5 s | Slow |
| > 5 s | Very slow (may indicate issue even if status `ok`) |

## SSL Certificates (`ssl-check.sh`)

| Status | Condition |
|--------|-----------|
| `ok` (`"ok": true`) | Certificate valid, `days_to_expiry >= 30` |
| `expiring_soon` (`"ok": false`) | `0 <= days_to_expiry < 30` |
| `expired` (`"ok": false`) | `days_to_expiry < 0` |
| error | Could not connect or parse certificate |

Default warning threshold: **30 days**. Override with `--warn-days N`.

## Overall Status Roll-up (`merge-health-report.py`)

The merged report uses a **worst-wins** policy across all component statuses:

| Priority | overall_status |
|----------|---------------|
| Highest | `critical` |
| Middle | `degraded` |
| Lowest | `healthy` |

A single critical ECS service failure sets `overall_status: "critical"` regardless
of other components.
