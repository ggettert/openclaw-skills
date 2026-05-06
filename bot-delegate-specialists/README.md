# bot-delegate-specialists

An OpenClaw plugin that dispatches structured, depth-heavy work to focused subagents running your installed specialty skills — instead of doing the work inline.

## What it does

When you ask for something like a thorough PR review or a Terraform audit, the dispatcher:

1. Matches your request against configured intent → skill mappings
2. Verifies the target skill is installed (and tells you how to install it if not)
3. Spawns a focused subagent that follows the matched skill
4. Yields, waits for completion, and summarises the result back to you

## Install

```bash
openclaw plugins install clawhub:openclaw-bot-delegate-specialists
```

## Default mappings

| Intent | Skill | Model |
|---|---|---|
| PR / pull request / code review | `structured-pr-review` | sonnet |
| Security audit / review / check | `structured-pr-review` | opus |
| Terraform review | `terraform-engineer` | sonnet |

Matched skills must be installed separately:

```bash
openclaw skills install clawhub:structured-pr-review
openclaw skills install clawhub:terraform-engineer
```

## Managing mappings

### CLI

```bash
# List current mappings (with indexes)
openclaw dispatcher mappings list

# Add a mapping
openclaw dispatcher mappings add \
  --intent "/\bmy request\b/i" \
  --skill my-skill \
  --model sonnet

# Remove a mapping by index
openclaw dispatcher mappings remove 2
```

### Chat-native

Ask your bot directly:

- *"Show my dispatcher mappings"*
- *"Add a mapping for deep research to my-research-skill"*
- *"Remove mapping 1"*

### Config

Mappings are stored under `plugins.entries.bot-delegate-specialists.config.defaultMappings` in your `openclaw.json`. Each entry:

```json
{
  "intent": "/regex or plain substring/i",
  "skill": "installed-skill-name",
  "model": "sonnet",
  "agentId": "optional-named-agent"
}
```

## Plugin config

```json
{
  "plugins": {
    "entries": {
      "bot-delegate-specialists": {
        "config": {
          "defaultMappings": [],
          "allowedAgentIds": [],
          "defaultModel": "sonnet",
          "runTimeoutSeconds": 1800
        }
      }
    }
  }
}
```

## Examples folder

`examples/persona-researcher/` contains a starter research persona skill. Install it manually if you want a basic research delegation target before a canonical research skill is available on ClawHub.
