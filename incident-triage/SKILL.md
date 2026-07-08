---
name: incident-triage
description: >
  Structured 5-step incident triage (classify, scope, correlate, investigate,
  act) for alerts from any monitoring source. Customizable escalation and runbook.
---

# Incident Triage

Structured incident triage for alerts from any monitoring source. Five steps, consistent every time.

## Triage Process

When an alert appears:

1. **Classify** — what type and severity? (see [references/triage-framework.md](references/triage-framework.md))
2. **Scope** — blast radius: who's affected, which environment, since when?
3. **Correlate** — what changed recently? Check deploys, merges, config changes
4. **Investigate** — guided checks based on alert type
5. **Act** — summarize, create ticket, escalate or close

See [references/triage-framework.md](references/triage-framework.md) for the full framework with checklists for each step.

## Alert Parsing

Common alert sources and how to extract key fields from them.

See [references/alert-patterns.md](references/alert-patterns.md) for patterns covering PagerDuty, Datadog, CloudWatch, uptime monitors, GitHub Actions, and custom webhooks.

## Escalation

When to page, when to watch, when to close. Severity-based response times.

See [references/escalation-guide.md](references/escalation-guide.md) — ships with common defaults, customize for your team's on-call structure.

## Customization

- **[references/escalation-guide.md](references/escalation-guide.md)** — escalation contacts, response times, communication channels. Customize for your on-call rotation.
- **[references/runbook-template.md](references/runbook-template.md)** — services, health endpoints, dashboards, log locations. Fill in your infrastructure so the agent knows where to look during investigation.

## References

- [references/triage-framework.md](references/triage-framework.md) — full 5-step triage process
- [references/alert-patterns.md](references/alert-patterns.md) — parsing alerts from common sources
- [references/escalation-guide.md](references/escalation-guide.md) — severity levels, response times, escalation policy
- [references/runbook-template.md](references/runbook-template.md) — your infrastructure map (customizable)

## Works Well With

- **github** (built-in) — check recent deploys and CI runs during correlation step
- **structured-pr-review** — review the PR that caused the incident
- **gh-issues** (built-in) — automated alert monitoring and triage spawning
