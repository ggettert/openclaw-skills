# Normalized Alert — v0

Shared JSON shape for structured AWS alerts after format-specific parsing.
Produced by skills that parse vendor-native alert formats; consumed by
skills that act on alerts (triage, routing, filtering).

*Version stability:* v0 is **pre-stable**. Fields may change as more
producers and consumers emerge. When shape stabilizes, the version will
bump to v1 and breaking changes will require a new version.

---

## Schema

```json
{
  "source": "security-hub | inspector2 | cloudwatch-alarm",
  "source_subtype": "guardduty | inspector | package-vulnerability | ...",
  "severity": "CRITICAL | HIGH | MEDIUM | LOW | INFORMATIONAL",
  "title": "Short one-line title",
  "summary": "Description or state reason",
  "account_id": "123456789012",
  "region": "us-west-2",
  "resource_ids": ["arn:aws:..."],
  "state": "ACTIVE | ALARM | OK | INSUFFICIENT_DATA | RESOLVED",
  "detected_at": "2026-04-22T21:04:00Z",
  "console_url": "https://console.aws.amazon.com/...",
  "raw": { "...": "..." }
}
```

## Field reference

| Field | Type | Required | Description |
|---|---|---|---|
| `source` | string enum | yes | The alert-source family. Current values: `security-hub`, `inspector2`, `cloudwatch-alarm`. New producers may add values. |
| `source_subtype` | string | no (may be `""`) | Format-specific sub-classification. Examples: `guardduty`, `inspector`, `package-vulnerability`, `network-reachability`. Empty for CloudWatch alarms. |
| `severity` | string enum | yes | Normalized severity: one of `CRITICAL`, `HIGH`, `MEDIUM`, `LOW`, `INFORMATIONAL`. |
| `title` | string | yes | One-line human-readable title. Falls back to `"(no title)"` if upstream data lacks one. |
| `summary` | string | yes | 1–500 character description or state reason. Longer text is truncated; full text remains in `raw`. |
| `account_id` | string (12 digits) | yes | AWS account ID where the alert originated. |
| `region` | string | no (may be `""`) | AWS region code (e.g. `us-west-2`). Derived from the event or first resource. May be empty for global events. |
| `resource_ids` | array<string> | yes (may be empty) | ARNs or identifiers of resources referenced by the alert. Empty strings are filtered out. |
| `state` | string enum | yes | Alert state. Union across sources: `ACTIVE` (Security Hub, Inspector), `ALARM`/`OK`/`INSUFFICIENT_DATA` (CloudWatch), `RESOLVED` (Inspector SUPPRESSED/CLOSED). |
| `detected_at` | string (ISO-8601) | no (may be `""`) | Timestamp when the alert was created or last updated. Source-specific preference order. |
| `console_url` | string (URL) | no (may be `""`) | Deep link to the AWS console. May be a best-effort construction; AWS console URL formats are not contractual. |
| `raw` | object | yes | The original source payload, preserved verbatim after any SNS envelope unwrap. Consumers can dig in for fields this contract doesn't surface. |

## Source-specific extensions

Producers may add source-specific optional fields beyond the base schema.
Documented extensions:

- *`inspector_score`* (number, 0.0-10.0): CVSS-derived score from Inspector
  v2 findings. Emitted by `aws-alert-handler` only for `source: "inspector2"`.

Consumers should tolerate unknown extension fields. Don't break on seeing
a field you don't recognize.

## Skip sentinel

Some parsers may filter known non-incident events at the source. When
that happens, the parser emits a *skip sentinel* in place of the
normalized shape:

```json
{
  "skip": "non-incident-alarm",
  "reason": "ecs-target-tracking-autoscaling",
  "alarm_name": "TargetTracking-...",
  "note": "..."
}
```

When the top-level key is `skip`, the payload is NOT a normalized alert
and consumers should drop the event silently. This is specifically
designed to let callers distinguish "parsed successfully" from
"intentionally filtered" without having to parse the full schema.

If using `parse-alert.sh` as the unified entry point, exit code `10`
indicates a skip sentinel; exit `0` indicates a normal parse.

## Producers

- [`aws-alert-handler`](../aws-alert-handler/) — Security Hub ASFF,
  Inspector v2, CloudWatch alarms

## Consumers (intended)

- [`incident-triage`](https://clawhub.ai/ggettert/incident-triage) —
  structured 5-step triage workflow
- Future: custom routing, severity-threshold filtering, cost-attribution
  tagging, etc.

## Versioning policy

- *v0* (current): pre-stable. Breaking changes allowed with clear notice
  in the producer's CHANGELOG-equivalent. Consumers should treat this
  as a moving target.
- *v1* (future): stabilized contract. Breaking changes require v2.
- *v2+*: future evolution.

When producer and consumer reference different versions, both should be
listed in their respective SKILL.md "interfaces" section so operators
know what's compatible.

## Examples

### Security Hub GuardDuty finding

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
  "detected_at": "2026-04-22T21:04:00.000Z",
  "console_url": "https://console.aws.amazon.com/securityhub/home?region=us-west-2#/findings?search=Id%3D...",
  "raw": { "SchemaVersion": "2018-10-08", "...": "..." }
}
```

### Inspector v2 vulnerability finding

```json
{
  "source": "inspector2",
  "source_subtype": "package-vulnerability",
  "severity": "HIGH",
  "title": "CVE-2026-2673 - openssl",
  "summary": "OpenSSL TLS 1.3 key exchange negotiation issue...",
  "account_id": "123456789012",
  "region": "us-west-2",
  "resource_ids": ["arn:aws:ecr:us-west-2:123456789012:repository/myapp/sha256:..."],
  "state": "ACTIVE",
  "detected_at": "2026-04-10T03:54:58.106Z",
  "console_url": "https://console.aws.amazon.com/inspector/v2/home?region=us-west-2#/findings/all?search=...",
  "inspector_score": 7.5,
  "raw": { "findingArn": "arn:aws:inspector2:...", "...": "..." }
}
```

### CloudWatch alarm

```json
{
  "source": "cloudwatch-alarm",
  "source_subtype": "",
  "severity": "INFORMATIONAL",
  "title": "CloudWatch alarm: prod-api-5xx-critical → ALARM",
  "summary": "Threshold Crossed: 3 datapoints > 10.0",
  "account_id": "123456789012",
  "region": "us-west-2",
  "resource_ids": ["arn:aws:cloudwatch:us-west-2:123456789012:alarm:prod-api-5xx-critical"],
  "state": "ALARM",
  "detected_at": "2026-04-22T21:04:00Z",
  "console_url": "https://console.aws.amazon.com/cloudwatch/home?region=us-west-2#alarmsV2:alarm/prod-api-5xx-critical",
  "raw": { "source": "aws.cloudwatch", "...": "..." }
}
```
