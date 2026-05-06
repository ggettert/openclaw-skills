# skill-router

Routing infrastructure for your OpenClaw skill ecosystem.

Configure intent → skill mappings and your bot automatically dispatches depth-heavy work to the right specialist — instead of doing it inline or asking you what to do.

## What it is

`skill-router` is a plugin that gives your bot a configurable routing layer on top of its installed skills. When you ask for something complex, the router:

1. Checks your configured mappings for a matching intent (regex or substring)
2. Verifies the target skill is installed — and tells you exactly how to install it if not
3. Spawns a focused subagent that runs the matched skill
4. Waits for the result and summarises it back

**The value is in what you bring to it.** The router ships with a few example mappings (PR review, security audit, Terraform review) but its real power is as the connective tissue for your own skill stack. Wire up whatever skills you use most, express the intents that match how you actually talk to your bot, and it handles the rest.

## Install

```bash
openclaw plugins install clawhub:openclaw-skill-router
```

## Quick start

Out of the box, three mappings are pre-configured. To use them, install the referenced skills:

```bash
openclaw skills install clawhub:structured-pr-review
openclaw skills install clawhub:terraform-engineer
```

Then just ask naturally:

> *"Do a thorough PR review of #42"*
> *"Security audit the new IAM changes"*
> *"Review the Terraform in devops-aws-minerva"*

The router matches, verifies the skill is installed, and dispatches.

## Add your own mappings

The router is only as good as the mappings you give it. Add your own:

```bash
# CLI
openclaw router mappings add \
  --intent "/\bdeep research\b|research.*on\b/i" \
  --skill my-research-skill \
  --model sonnet

openclaw router mappings list
openclaw router mappings remove 2
```

Or ask your bot directly:
- *"Add a mapping for summarising Slack threads to my-summariser skill"*
- *"Show my router mappings"*
- *"Remove mapping 1"*

## Config reference

```json
{
  "plugins": {
    "entries": {
      "skill-router": {
        "config": {
          "defaultMappings": [
            {
              "intent": "/regex or plain substring/i",
              "skill": "installed-skill-name",
              "model": "sonnet",
              "agentId": "optional-named-agent"
            }
          ],
          "allowedAgentIds": [],
          "defaultModel": "sonnet",
          "runTimeoutSeconds": 1800
        }
      }
    }
  }
}
```

### Intent matching

- **Plain string** — case-insensitive substring match. Use for short exact phrases.
- **`/regex/i`** — full regex with flags. Use for natural phrasing variations.
  - `/\bterraform\b.*\breview\b|\breview\b.*\bterraform\b/i` matches *"review the terraform"*, *"thorough terraform review"*, *"please review my terraform module"*

## Free-form fallback

If no mapping matches, the router falls back to free-form skill matching — it reads your installed skills and picks the best fit. Mappings add speed and precision; the fallback handles everything else.

## Examples

`examples/persona-researcher/` contains a starter research persona skill. Copy it into your workspace skills directory as a starting point if you don't have a canonical research skill yet.

## Default mappings

| Intent | Skill | Model |
|---|---|---|
| PR / code review | `structured-pr-review` | sonnet |
| Security audit | `structured-pr-review` | opus |
| Terraform review | `terraform-engineer` | sonnet |

Skills must be installed separately — see [Quick start](#quick-start).
