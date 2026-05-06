---
name: delegate-to-specialist
description: >
  Spawn a focused subagent to handle structured, depth-heavy work that
  maps to one of your installed skills, instead of doing it inline. Use
  when the user asks for a thorough review, structured analysis, or
  long-form deliverable. Picks the matching installed skill, spawns a
  subagent that follows it, awaits the result,
  and summarizes back. Skip for quick answers, ongoing conversation, or
  work needing mid-stream user confirmation.
---

# Delegate to Specialist

Spawn a focused subagent that follows one of your already-installed skills,
instead of doing the work inline. Saves your main turn from being clogged
with long analysis, gives the subagent fresh context, and lets you match
model strength to task type.

## When to delegate

Delegate when *all* of these are true:

- The work has a structured deliverable (review, report, summary, draft)
- Doing it inline would take more than one uninterrupted turn, or would
  produce a long-form document (full review, research report, structured
  analysis)
- The user is OK with a "I'll have a specialist handle this and report back" flow
- One of your installed skills clearly fits the request

## When NOT to delegate

- Quick factual lookups or one-shot answers
- Active back-and-forth conversation
- Work needing mid-stream user confirmation or iteration
- Anything where context from the current thread is load-bearing and can't
  be cleanly summarized into a spawn task
- The user explicitly asked *you* to do it, not a specialist
- No installed skill clearly fits — better to do it inline or ask before
  spawning

## How to pick the right skill

*Step 0 — read your plugin config.* Call the `gateway` tool with
`action: config.get` (no params). Navigate to
`plugins.entries.skill-router.config` in the response to get
`defaultMappings`, `allowedAgentIds`, `defaultModel`, and
`runTimeoutSeconds`.

If `defaultMappings` is missing or empty, the user has not added custom
mappings — use these seeded defaults:

| Intent | Skill | Model |
|---|---|---|
| `/\b(pr\|pull[- ]request\|code)\b.*\breview\b/i` | `structured-pr-review` | sonnet |
| `/\bsecurity\b.*\b(audit\|review\|check)\b/i` | `structured-pr-review` | opus |
| `/\bterraform\b.*\breview\b\|\breview\b.*\bterraform\b/i` | `terraform-engineer` | sonnet |

Each mapping has this shape:
```json
{
  "intent": "/regex/i or plain substring",
  "skill":  "installed-skill-name",
  "model":  "sonnet",
  "agentId": "optional-named-agent"
}
```

*Step 1 — walk mappings; verify each candidate before committing.*
For each mapping in order:

1. Test whether `intent` matches the user's request:
   - *Plain string* — case-insensitive substring match.
   - *Regex* (wrapped in `/…/i`) — full regex with flags. Strongly preferred
     for natural phrasing variations.
2. **If the intent matches**, immediately check whether `skill` appears in
   your `<available_skills>` block before doing anything else:
   - *Skill present* — use this mapping. Note its `model` and `agentId`.
   - *Skill missing, default mapping* — tell the user and provide the install
     command. Do not spawn.
     > *"I'd route this to `structured-pr-review` but it's not installed.
     > Run `openclaw skills install clawhub:structured-pr-review` to add it,
     > then try again."*

     Known install commands for the seeded defaults:
     | Skill | Install command |
     |---|---|
     | `structured-pr-review` | `openclaw skills install clawhub:structured-pr-review` |
     | `terraform-engineer` | `openclaw skills install clawhub:terraform-engineer` |
   - *Skill missing, user-defined mapping* — skip silently, try the next
     mapping.
3. If no mapping matches (or all matched skills are missing), go to Step 2.

*Step 2 — free-form fallback.* Your installed skills' descriptions are
already in your context. Match the user's request against them and pick
the most specific fit. `defaultMappings` are *hints*, not gates — if
free-form match finds a clearly-better skill, prefer it and say so.

If two skills equally fit, ask the user which to use. If no skill fits
at all, say so and offer to handle it inline.

## How to spawn

When a skill is chosen:

1. *Brief acknowledgment to the user* up front:
   *"Spinning up a subagent to handle this with the `<skill-name>` skill — back when it's done."*
2. Call `sessions_spawn` with:
   - `task`: a concise statement that *names the skill explicitly* and
     gives the subagent everything it needs to act. Always include an
     explicit output file path — this is required for interrupt recovery:
     ```
     Use the `<skill-name>` skill to <do the task>.
     <Relevant context: links, file paths, prior decisions.>
     Write the deliverable to: <explicit file path>
     Report back when done.
     ```
   - `model`: from the matched mapping, else from `defaultModel`
     (typically `sonnet`). Override to `opus` for hard reasoning,
     contested judgment calls, or security-sensitive work; `haiku` for
     fast scan/summarize when available.
   - `runtime`: `subagent` *(required; accepted value as of openclaw >=2026.5.3)*
   - `agentId`: only if the matched mapping specifies one *and* it
     appears in plugin config `allowedAgentIds`. Otherwise omit (spawns
     an isolated native subagent with no conversation history).
   - `context`: `isolated` — the subagent doesn't need your current
     transcript; it'll load the skill itself
   - `runTimeoutSeconds`: from plugin config `runTimeoutSeconds`
     (default 1800, 30-min ceiling)
   - `label`: short descriptor like `pr-review-196` for traceability
   - Always record the `childSessionKey` (the `childSessionKey` field
     in the `sessions_spawn` response object) and the deliverable file
     path for use in interrupt recovery.
   - *Bias the subagent immediately:* name the target skill explicitly
     in the task (e.g. `Use the \`structured-pr-review\` skill to...`).
     This avoids relying on the subagent to re-derive what you've
     already decided.

   If `sessions_spawn` itself fails (bad agentId, runtime error), catch
   the error, tell the user, and offer to handle the request inline.
3. Call `sessions_yield` to wait for the subagent's completion.

## Handling the result

When the subagent's completion event arrives:

- *Lead with the answer or recommendation* — don't dump the full output
  back into chat
- *Mention which skill was used* for transparency
  (*"The `structured-pr-review` specialist found 4 SHOULD FIX issues..."*)
- If the deliverable is long-form (>20 lines), the subagent should have
  written it to a file — link to that file rather than inlining the
  contents
- If the subagent failed or produced something incomplete, say so; don't
  pretend the result is complete

## Mid-session interrupts and lost announces

If the user sends a message *while a subagent is still running*, your
`sessions_yield` is broken by their message. The subagent will finish and
attempt to announce, but that event may not reach you if the session is
already handling an unrelated turn.

**When the user sends a message while you have a subagent running:**
1. *Surface it immediately.* Before responding to their new request, note
   that a specialist is still running:
   *"Quick heads-up — I still have a `<label>` specialist running in the
   background. I'll update you when it finishes. In the meantime: ..."*
2. Track the `childSessionKey` returned by `sessions_spawn`. Keep it in
   your working context until the announce arrives.

**At the start of any turn where a completion announce was expected but
never arrived:**
1. Check the deliverable file the subagent was instructed to write. If it
   exists and was modified recently, the subagent completed successfully —
   read it and surface the result to the user:
   *"The `<label>` specialist finished — here's what it found..."*
2. If the file doesn't exist, the subagent may still be running or may have
   failed. Let the user know and offer to retry or handle inline.
3. Always record the deliverable file path when spawning so you can check
   it on recovery.

Do *not* silently drop a pending subagent because the user asked something
else. Always close the loop.

## Managing your mappings

Users can customise `defaultMappings` without editing JSON directly.

### Chat-native

When the user asks to add, remove, or list their router mappings, handle it
inline using the `gateway` tool (`config.patch`). The config key is
`plugins.entries.skill-router.config.defaultMappings` (plugin id
`skill-router`, not the skill name):

- *"show my router mappings"* → read that path and list in a readable table.
- *"add a mapping for \<request\> to \<skill\>"* → append to the array via
  `config.patch`, confirm back, remind them a gateway restart applies it.
- *"remove mapping \<n\>"* → splice the array by index, confirm, remind about
  restart.

Always show a preview of the change before writing it. Never overwrite the
entire array when the user intends to add or remove a single entry.

### CLI

This plugin also ships a `router` CLI command:

```bash
# List current mappings (with indexes)
openclaw router mappings list

# Add a new mapping
openclaw router mappings add \
  --intent "/\\bmy request\\b/i" \
  --skill my-skill \
  --model sonnet

# Remove mapping by index
openclaw router mappings remove 2
```

After any CLI change: `openclaw gateway restart` (or your platform equivalent)
to apply.

## Boundaries

- *Don't* delegate work the user told *you* to do. If they address you
  by name and ask you to do something, that's directed at you. Either do
  it inline or ask if they want a subagent to handle it instead.
- *Don't* spawn multiple subagents in parallel for the same request unless
  the user asks for it explicitly. One specialist per delegation.
- *Don't* forget about running subagents when the user sends an unrelated
  message. Track pending `childSessionKey` values and surface their results
  as soon as they complete, even if the conversation has moved on.
- *Don't* delegate if you've already started the work inline in the same
  turn — finish what you started.
- *Don't* delegate sensitive/private content out of scope of the
  workspace — the subagent inherits the workspace, but be aware of what
  context you're embedding in the spawn task.
