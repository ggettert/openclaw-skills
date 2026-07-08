# Lobster Integration — aws-ecs-monitor

`aws-ecs-monitor` supports an optional [Lobster](https://github.com/openclaw/lobster)
orchestration path. Lobster is not required; the direct script path is always available as fallback.

## How it works

```
run-health-check.sh          ← auto-detects Lobster
  ├── Lobster available  →  ecs-health-workflow.lobster  (structured pipeline)
  └── No Lobster         →  direct pipe-through pattern  (current behavior)
```

The Lobster workflow (`scripts/ecs-health-workflow.lobster`) runs the same
underlying scripts — `ecs-health.sh`, `cloudwatch-logs.sh`, `probe-endpoint.sh`,
`ssl-check.sh` — and pipes their output through `merge-health-report.py`.
`scripts/lobster-safe-run.sh` wraps each step so non-zero exit codes (exit 1 =
degraded) don't abort the workflow before the merge step runs.

## Using the Lobster path

### Auto-detect (preferred)

```bash
scripts/run-health-check.sh my-cluster --region us-west-2
```

Lobster is used when `lobster` is on `PATH` or `npx @clawdbot/lobster` succeeds.

`run-health-check.sh` can be invoked from **any working directory** — it
detects the skill root and `cd`s there before handing off to Lobster so the
workflow's relative `scripts/...` paths resolve correctly.  The direct fallback
path (no Lobster) uses absolute paths throughout and is also cwd-independent.

### Direct Lobster invocation

> **Note:** The workflow uses relative `scripts/...` paths, so direct `lobster run`
> calls must be run from the **skill root directory** (`aws-ecs-monitor/`).  Use
> `run-health-check.sh` when you need cwd independence.

```bash
cd aws-ecs-monitor/   # must be at skill root
lobster run --file scripts/ecs-health-workflow.lobster \
  --args-json '{"cluster":"my-cluster","region":"us-west-2"}'
```

### With optional checks

```bash
lobster run --file scripts/ecs-health-workflow.lobster \
  --args-json '{
    "cluster": "prod",
    "region": "us-west-2",
    "endpoint": "https://api.example.com/health",
    "ssl_host": "api.example.com",
    "minutes": 60
  }'
```

### Tool mode (machine-readable Lobster envelope)

```bash
lobster run --mode tool --file scripts/ecs-health-workflow.lobster \
  --args-json '{"cluster":"my-cluster"}'
```

Returns a JSON object with `ok`, `status`, `output` (the ecs-health-v0 report),
and `requiresApproval` / `requiresInput`.

### Dry-run (no AWS calls)

```bash
lobster run --dry-run --file scripts/ecs-health-workflow.lobster \
  --args-json '{"cluster":"my-cluster"}'
```

## Forcing the fallback path

```bash
# Skip Lobster entirely
scripts/run-health-check.sh my-cluster --no-lobster

# Or invoke directly (always works, no Lobster needed)
{
  scripts/ecs-health.sh --json my-cluster --region us-west-2
  ECS_CLUSTER=my-cluster scripts/cloudwatch-logs.sh diagnose --json --minutes 30
} | scripts/merge-health-report.py --json
```

## Installing Lobster

Lobster source lives at `github.com/openclaw/lobster`; the npm package is currently published as `@clawdbot/lobster`.

```bash
npm install -g @clawdbot/lobster
lobster doctor   # verify
```

Or use without installing via `npx @clawdbot/lobster`.

## Workflow args reference

| Arg | Type | Default | Description |
|-----|------|---------|-------------|
| `cluster` | string | — | ECS cluster name (required) |
| `region` | string | `us-east-1` | AWS region |
| `endpoint` | string | `""` | HTTP endpoint to probe; empty skips |
| `ssl_host` | string | `""` | Hostname for SSL check; empty skips |
| `minutes` | integer | `30` | CloudWatch lookback window |

## Workflow steps

| Step ID | Script | Skippable |
|---------|--------|-----------|
| `ecs_check` | `ecs-health.sh` | No |
| `cloudwatch_check` | `cloudwatch-logs.sh diagnose` | No |
| `probe_check` | `probe-endpoint.sh` | Yes (if `endpoint` empty) |
| `ssl_check` | `ssl-check.sh` | Yes (if `ssl_host` empty) |
| `merge` | `merge-health-report.py` | No |

## Output format

The final merged output always conforms to
[`ecs-health-v0`](ecs-health-v0.md) regardless of which path ran.

### Normal mode vs tool mode shape

| Mode | Output shape | Notes |
|------|-------------|-------|
| Normal (default) | `{ cluster, region, overall_status, … }` | `run-health-check.sh` unwraps any singleton array Lobster emits, so callers always receive a plain ecs-health-v0 object. |
| Tool mode (`--tool-mode`) | Lobster envelope `{ ok, status, output, … }` | Raw Lobster envelope is passed through unchanged; caller parses `overall_status` from the nested payload. |

If Lobster emits a one-element list containing the health object (a known
Lobster serialization artifact), normal mode automatically unwraps it to the
object form. Any other unrecognized shape causes rc=2 with diagnostic stderr.
