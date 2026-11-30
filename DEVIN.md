# pstack for Devin

This fork of [michael-denyer/pstack-claude](https://github.com/michael-denyer/pstack-claude) packages pstack as a Devin plugin. It tracks upstream `main` and adds a thin Devin layer. Everything else is upstream's, unchanged.

## Install and update

On the machine that maintains this fork, install from the checkout. Devin links the installed plugin to it, so whatever `main` holds is live in the next session:

```shell
devin plugins install --local ~/Developer/Repos/pstack-devin/plugins/pstack
```

Anywhere else, install from GitHub, and update after each push:

```shell
devin plugins install --local xjoker/pstack-devin#plugins/pstack
devin plugins update pstack
```

Skills load as `pstack:<name>` (for example `/pstack:poteto-mode`), and subagent profiles as `pstack:poteto-agent`, `pstack:comment-sicko`, and the two `pstack:thermo-nuclear-*` reviewers. Remove any skills-only pstack install from `~/.agents/skills/` first, or Devin lists every skill twice.

To turn off automatic routing, write `session hook: off` in `~/.config/devin/pstack-models.md`, or set `PSTACK_SESSION_HOOK=off`.

## The Devin layer

Upstream's Claude Code hook never takes effect on Devin (facts F1 and F2 below), and Devin reads hooks only from `hooks/hooks.json` (F3). That one upstream file is replaced. Everything else in the layer is a file upstream does not have:

| File | Purpose |
|------|---------|
| `plugins/pstack/hooks/hooks.json` | Replaced. Runs the Devin adapter on every session start and resume. |
| `plugins/pstack/hooks/devin-session-start.sh`, `devin-context.awk` | Adapter: prints upstream's `session-start-context.md` unchanged, as JSON `additionalContext`, unless the sheet or environment turns routing off. |
| `plugins/pstack/AGENTS.md` | Always-on rule pointing at `devin-tools.md`. Survives compaction and reaches subagents (F7). |
| `plugins/pstack/.devin-plugin/plugin.json` | Devin manifest, which wins over `.claude-plugin/plugin.json` (F5). Its version follows upstream. |
| `plugins/pstack/skills/poteto-mode/references/devin-tools.md` | Maps pstack's Claude Code tools, dispatch parameters, and models to Devin's. |
| `tools/devin/` | `sync-upstream.sh`, `check.sh`, and `probe-devin.sh`. |
| `.devin/skills/` | `sync-upstream` and `devin-compat-audit`, the two procedures below, as skills in this repository. |
| `DEVIN.md` | This file. |

Keep Devin changes in new files, so upstream merges stay conflict-free. `hooks/hooks.json` is the only exception.

Devin also reads the plugin-root `hooks.json`, which is Antigravity's, and logs `Unrecognized hook content` for it at session start. The warning is harmless.

## SOP

| When | Run | Result |
|------|-----|--------|
| Weekly, or for a specific upstream release | `/sync-upstream` in a Devin session in this repository | `main` = upstream `main` + the Devin layer, pushed after your approval, and the installed plugin updated |
| `devin --version` differs from the audited version below, or `check.sh --e2e` fails | `/devin-compat-audit` | The facts ledger, `devin-tools.md`, and the adapter match the installed Devin |

`sync-upstream.sh` refuses to merge while the installed Devin differs from the audited version, so an audit always comes first.

Run the `devin` CLI from scripts with a clean environment (F8). The first CLI command after `devin auth login` can add a managed PATH block to `~/.bashrc`.

## Devin facts this layer depends on

Audited Devin CLI: 3000.14.30833 (2026-11-30)

`tools/devin/probe-devin.sh` rechecks every fact with an ID starting with F, against a throwaway plugin, and exits non-zero when one no longer holds. Facts starting with D come from Devin's documentation (`devin-cli` skill, or the docs folder inside the Devin app) and are re-read during an audit.

| ID | Devin behavior | What the layer does about it |
|----|----------------|------------------------------|
| F1 | A `SessionStart` hook's `matcher` is not matched against the session `source`. Upstream's `startup\|resume\|clear\|compact` never fires; `""` fires, with `source` on stdin. | `hooks.json` uses `""`. |
| F2 | `SessionStart` plain stdout does not reach the agent; JSON `hookSpecificOutput.additionalContext` does. | The adapter prints JSON. |
| F3 | A plugin's `hooks/hooks.json` loads; a `hooks` field in `.devin-plugin/plugin.json` is ignored. | `hooks/hooks.json` is replaced. |
| F4 | Plugin hooks receive `DEVIN_PLUGIN_ROOT`, `PLUGIN_ROOT`, and `CLAUDE_PLUGIN_ROOT`, also expanded in the command string. | The command uses `${DEVIN_PLUGIN_ROOT}`. |
| F5 | `.devin-plugin/plugin.json` takes precedence over `.claude-plugin/plugin.json`. | The Devin manifest names the plugin. |
| F6 | Plugin agents register as `<plugin>:<agent>` profiles; the `skill` tool accepts `<plugin>:<skill>`, and skill lists also show the bare name. | `devin-tools.md` maps `subagent_type` to those profiles and requires `pstack:` skill names. |
| F7 | A plugin-root `AGENTS.md` is an always-on rule in the main session and in subagents. `SessionStart` context does not reach subagents (the probe's INFO line). | The pointer to `devin-tools.md` lives there, and kickoffs carry the skill paths. |
| F8 | Inside a Devin agent shell the CLI reports "Not logged in"; with `env -i` and a minimal PATH it uses the stored login. | Scripts run the CLI with `env -i`. |
| D1 | `run_subagent` takes a profile, not a model or effort. `subagent_general` runs on the parent's model; `subagent_explore` and custom profiles without `model` run on the default subagent model (`agent.subagent_model` overrides it). | `devin-tools.md` Model names |
| D2 | Subagents cannot start subagents unless their profile sets `max-nesting`; background subagents get only already-approved tools; `ask_user_question` is never given to subagents. | `devin-tools.md` Subagent policy |
| D3 | Context injection is documented for `SessionStart`, `UserPromptSubmit`, and `PostToolUse` only. `/clear` starts a new session. | `devin-tools.md` Session routing hook |
| D4 | Project skills live in `.devin/skills/`, personal skills in `~/.config/devin/skills/`; Devin also reads `.claude/skills/`, `CLAUDE.md`, and `AGENTS.md`. | `devin-tools.md` driver and per-skill tables |
