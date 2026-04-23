---
name: aws-alert-handler
description: >
  Normalize structured AWS alerts (Security Hub ASFF findings, Inspector
  v2 findings, CloudWatch alarms) into a consistent JSON shape. Handles
  raw alerts, SNS-wrapped payloads, and EventBridge envelopes. Use when
  an AWS alert — from any delivery path — needs structured extraction
  before further handling, or when handing off to `incident-triage`.
---

# AWS Alert Handler

Normalize structured AWS alerts into a consistent JSON shape. Works
standalone (extract fields, emit normalized JSON) or as the first step
of an [`incident-triage`](https://clawhub.ai/ggettert/incident-triage)
workflow.

## Use this skill when

- A Security Hub finding, Inspector v2 finding, or CloudWatch alarm
  arrives as JSON (via webhook, API call, or pasted content)
- You need consistent structured fields (severity, account, region,
  resource IDs) regardless of which AWS alert format came in
- You want to hand off to a triage workflow after normalizing

## Scope

Parses:
- Security Hub findings (ASFF format)
- Inspector v2 findings (raw API format or EventBridge `Inspector2 Finding` envelope)
- CloudWatch alarm state-change events (EventBridge or SNS-direct shape)
- Any of the above wrapped in an SNS `Notification` envelope (unwrapped automatically)

Format details in [references/alert-formats.md](references/alert-formats.md).

Does not parse custom-formatted Slack messages, AWS Chatbot-rendered
output, or AWS Cost Anomaly findings. See
[references/alert-formats.md](references/alert-formats.md) for what to
do with those.

## Usage

Pipe any alert JSON into the unified entry point:

```bash
cat alert.json | scripts/parse-alert.sh
echo "$ALERT_JSON" | scripts/parse-alert.sh
```

`parse-alert.sh` auto-detects the format, unwraps SNS envelopes, and
dispatches to the right format-specific parser.

For webhook-based delivery (SNS → OpenClaw `/hooks/aws-alert`) see
[references/webhook-setup.md](references/webhook-setup.md).

## Normalized output shape

Conforms to the shared [`normalized-alert-v0`](../interfaces/normalized-alert-v0.md)
interface. Summary below; full contract in the interface doc.


```json
{
  "source": "security-hub",
  "source_subtype": "guardduty",
  "severity": "HIGH",
  "title": "SSH brute force attempt detected on i-abc123",
  "summary": "An EC2 instance is the target of SSH brute force attacks.",
  "account_id": "123456789012",
  "region": "us-west-2",
  "resource_ids": ["arn:aws:ec2:us-west-2:123456789012:instance/i-abc123"],
  "state": "ACTIVE",
  "detected_at": "2026-04-22T21:04:00Z",
  "console_url": "https://console.aws.amazon.com/securityhub/...",
  "raw": { "SchemaVersion": "2018-10-08", "...": "..." }
}
```

Field reference:
- `source`: `security-hub | inspector2 | cloudwatch-alarm`
- `source_subtype`: format-specific (e.g. `guardduty`, `package-vulnerability`, or empty for alarms)
- `severity`: `CRITICAL | HIGH | MEDIUM | LOW | INFORMATIONAL`
- `state`: `ACTIVE | ALARM | OK | INSUFFICIENT_DATA | RESOLVED`

Inspector v2 findings additionally include `inspector_score` (CVSS-derived
0.0-10.0) when present. Severity mapping rules and the CloudWatch alarm
noise filter: [references/severity-mapping.md](references/severity-mapping.md).

## Exit codes

`parse-alert.sh` exits:
- `0` — normal parse success; stdout is the normalized JSON
- `2` — payload didn't match any known format; stderr lists accepted shapes
- `3` — missing `jq`
- `4` — SNS `SubscriptionConfirmation` (not an alert); stderr includes the `SubscribeURL`
- `10` — non-incident alarm filtered out; stdout is the skip sentinel (see below)

## Skip sentinel

The CloudWatch parser emits a skip sentinel instead of a normalized
payload for known non-incident alarms (ECS TargetTracking autoscaling,
Elastic Beanstalk default alarms, EC2 AutoScaling policies, Synthetics
canary state changes). When this happens, `parse-alert.sh` exits 10 and
stdout is:

```json
{ "skip": "non-incident-alarm", "reason": "...", "alarm_name": "..." }
```

On exit 10, drop the event: do not invoke downstream handling, do not
post to chat.

## Optional: hand off to incident-triage

If `incident-triage` is installed and the alert warrants triage, invoke
it and pass the full normalized payload — the shape includes everything
triage needs to classify, scope, correlate, investigate, and advise.

## Works well with

- [`ggettert/incident-triage`](https://clawhub.ai/ggettert/incident-triage) — recommended downstream for full triage workflow.
- `github` — used by `incident-triage` during the Correlate step.

## Security

- Parser scripts run locally; no external API calls.
- The `raw` field preserves the full original payload. If alerts may
  contain sensitive data, strip `raw` before posting anywhere visible.
- For webhook-delivered alerts: OpenClaw's bearer-token auth protects
  the endpoint, but SNS does not send your bearer token by default. See
  [references/webhook-setup.md](references/webhook-setup.md#security-sns-signature-verification-important)
  for spoofing risk and mitigation patterns.
