# openclaw-skills

AgentSkills I've published to [ClawHub](https://clawhub.ai/ggettert).

## Skills

| Skill | Description |
|---|---|
| [`aws-alert-handler`](./aws-alert-handler/) | Normalize AWS alert JSON (Security Hub ASFF, Inspector v2, CloudWatch alarms) into a consistent shape for downstream triage. |
| [`aws-ecs-monitor`](./aws-ecs-monitor/) | AWS ECS health monitoring with CloudWatch log analysis — ECS services, ALB targets, SSL certs, ecs-health-v0 JSON. |
| [`incident-triage`](https://clawhub.ai/ggettert/incident-triage) | Structured 5-step incident triage (classify → scope → correlate → investigate → act). Source not in this repo yet. |
| [`structured-pr-review`](./structured-pr-review/) | Layered PR code review with severity tiers (MUST FIX/SHOULD FIX/SUGGESTION) and a mode for addressing reviewer comments. Default path uses `gh` CLI only; optional Lobster pipeline for parallel data gathering. |

## Interfaces

Shared JSON shapes that let skills compose. Documented as versioned
contracts so producers and consumers can evolve independently.

| Interface | Status | Description |
|---|---|---|
| [`normalized-alert-v0`](./interfaces/normalized-alert-v0.md) | pre-stable | Common shape for AWS alerts after format-specific parsing. Produced by `aws-alert-handler`, consumed by `incident-triage` and future routing/filtering skills. |

## Installing

Via ClawHub:
```bash
openclaw plugins install clawhub:ggettert/<skill-name>
```

## Contributing

Issues and PRs welcome. Feature requests for specific skills: please file against the individual skill, not the repo as a whole.

## License

Apache-2.0. See [LICENSE](./LICENSE).
