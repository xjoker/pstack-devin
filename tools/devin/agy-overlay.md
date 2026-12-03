
## Fork additions (xjoker/pstack-devin)

This install adds these rules on top of the mapping above. Where they disagree with it, they win.

### pstack's swarm skill is `pstack-swarm`

Antigravity ships its own `swarm` skill, and Antigravity names a skill by the `name` in its frontmatter. This install renames pstack's swarm skill to `pstack-swarm`, and its file stays at `skills/swarm/SKILL.md`.

- Where a pstack skill or playbook names the **swarm** skill, `/swarm`, or "Fan-out → swarm", it means `pstack-swarm`. Read `skills/swarm/SKILL.md` from the `<skills>` entry named `pstack-swarm`.
- The user starts it as `/pstack-swarm` in the app and `/pstack:pstack-swarm` in `agy -p`.
- A `/swarm` the user types is always Antigravity's native swarm, never pstack's.

### Dispatch when the native swarm is running

When the session has the `swarm` tool, the user started Antigravity's native swarm and you are its coordinator under that skill's rules. Run pstack's fan-out through it:

- Each worker is `swarm{action:"add", name, brief}`. Start every brief with the `Read <path>/worker.md before anything else.` line that `poteto-mode` requires.
- Take each role's model from the saved pstack model choices that the `SessionStart` hook injected. Never read `~/.gemini/config/pstack-models.md` yourself: Antigravity blocks agent tools from it. In this install a saved line can name a concrete model ID as well as a tier, and only a tier goes to `invoke_subagent`'s `Model`.
- Set `model` to the role's saved model when it is a model ID that `swarm{action:"models"}` lists. The sheet records the user's model choice, so it meets the native rule that only the user picks a worker's model. Leave `model` off for `inherit-parent`, `auto`, a tier name (`pro`, `flash`, `flash_lite`), or a role with no line.
- Diverse-model panels (`arena`, `interrogate`) give each seat its own listed model.

### Concrete models without the native swarm

`invoke_subagent` takes only the tiers `inherit`, `flash_lite`, `flash`, and `pro`. When a role's saved model is a concrete model ID that `agy models` lists, such as `claude-opus-5-5-high` or `gemini-4-hydrogen-high`, run that worker as a headless `agy` instead:

```sh
agy --model <id> --output-format json --print-timeout 1800s -p='<brief>'
```

- Put `--model` before `-p`. `-p` takes the next argument as its prompt.
- Run it with `run_command` in the background and check on it with `manage_task`. The JSON result carries `response` and `conversation_id`. Continue the same worker with `--conversation <id>`.
- A worker that writes files runs in its own `git worktree add` directory. `cd` there in the same command.
- The worker runs under the user's own `agy` permission settings. Never add `--dangerously-skip-permissions`.
- Never read or reuse `agy`'s stored credentials, and never expose `agy` to another tool as a model endpoint.

When `setup-pstack` writes the Antigravity sheet, offer the IDs `agy models` lists alongside the tiers, in lowercase as listed; the hook drops a line with any other entry. A tier dispatches through `invoke_subagent`, and an ID dispatches through the native swarm or a headless `agy`.

### Quota

As of 2026-12-01 Antigravity no longer bills custom and plugin agents at 4x, so the 4x reason in Subagent policy is out of date. This install still omits `agents/`, so keep using `self` and `research`.
