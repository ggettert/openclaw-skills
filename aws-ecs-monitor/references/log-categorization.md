# Log Categorization

Rules used by `cloudwatch-logs.sh diagnose` and `merge-health-report.py`
when processing CloudWatch log events. Each event is matched against the
categories below; the counts appear in the `logs.errors_categorized` map
of an [`ecs-health-v0`](../../interfaces/ecs-health-v0.md) envelope.

---

## Error Categories

Regex patterns are applied per log line (case-insensitive where noted).

| Category | Regex pattern | Notes |
|----------|--------------|-------|
| `panic` | `\bpanic\b` (case-insensitive) | Go panics, Python panics |
| `fatal` | `\bfatal\b` (case-insensitive) | Fatal-level log statements |
| `oom` | `out of memory`, `OOMKilled`, `oom_kill` (case-insensitive) | Out-of-memory kills |
| `timeout` | `timeout`, `timed out`, `deadline exceeded` (case-insensitive) | Request, connection, and context deadlines |
| `connection_error` | `connection refused`, `connection reset`, `ECONNREFUSED` (case-insensitive) | Network connectivity failures |
| `http_5xx` | `HTTP/\d "\d{3}"` or `status[=: ]+5\d{2}` | HTTP 5xx in access logs or structured logs |
| `python_traceback` | `Traceback (most recent call last)` | Python exception tracebacks |
| `exception` | `\bexception\b` (case-insensitive) | Generic exception mentions |
| `auth_error` | `permission denied`, `unauthorized`, `forbidden`, `AccessDenied` (case-insensitive) | IAM + application auth failures |
| `structured_error` | `"level"\s*:\s*"error"` | JSON-structured log lines with `level: error` |
| `error` | `\bERROR\b` (case-insensitive) | Catch-all for generic ERROR tokens |

A single log line can match multiple categories (counts are additive, not exclusive).

## ALB Noise Filter

Health-check traffic from the Application Load Balancer is automatically
excluded from error counts and HTTP status distributions.

**Pattern:**
```
"(GET|HEAD) /health(check|z|/check)? HTTP/\d
```

This matches common ALB health-check paths:
- `GET /health HTTP/1.1`
- `HEAD /healthcheck HTTP/1.1`
- `GET /healthz HTTP/1.1`
- `GET /health/check HTTP/1.1`

Filtered events are tallied separately in `logs.alb_noise_filtered_count`
so operators can verify the filter is working without losing the signal.

**Why this matters:** In high-traffic ECS deployments, ALB health-checks
can account for hundreds of log lines per minute. Without filtering, they
skew `http_5xx` counts and drown out real application errors.

To customize health-check paths (e.g. `/ping`, `/ready`), extend the
filter pattern in `cloudwatch-logs.sh` before the `ALB_NOISE_PATTERN`
assignment.

## Restart Detection

The `restarts` command and `diagnose` sub-command detect container lifecycle
events using two pattern groups:

**Startup indicators:**
- `starting`, `started`, `listening`, `running on`, `ready`
- Framework-specific: `uvicorn running`, `gin-gonic`, `next start`

**Shutdown indicators:**
- `shutting down`, `stopped`, `sigterm`, `sigquit`, `graceful shutdown`

Each matching event is included in `logs.restart_events[]` with its
timestamp, kind (`startup` or `shutdown`), and the log message (truncated
to 200 chars).

A spike in restart events paired with OOM or panic errors usually indicates
a crash loop — route to incident triage.
