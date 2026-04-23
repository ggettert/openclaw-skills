# openclaw-skills

AgentSkills I've published to [ClawHub](https://clawhub.ai/ggettert).

## Skills

| Skill | Description |
|---|---|
| [`aws-alert-handler`](./aws-alert-handler/) | Normalize AWS alert JSON (Security Hub ASFF, Inspector v2, CloudWatch alarms) into a consistent shape for downstream triage. |
| [`incident-triage`](https://clawhub.ai/ggettert/incident-triage) | Structured 5-step incident triage (classify → scope → correlate → investigate → act). Source not in this repo yet. |

## Installing

Via ClawHub:
```bash
openclaw plugins install clawhub:ggettert/<skill-name>
```

## Contributing

Issues and PRs welcome. Feature requests for specific skills: please file against the individual skill, not the repo as a whole.

## License

Apache-2.0. See [LICENSE](./LICENSE).
