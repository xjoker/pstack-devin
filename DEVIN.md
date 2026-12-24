# pstack for Devin

This fork of [michael-denyer/pstack-claude](https://github.com/michael-denyer/pstack-claude) adds Devin to the runtimes pstack supports. It follows upstream releases and adds a thin Devin layer; everything else is upstream's, unchanged. Every runtime upstream supports installs this fork the way it installs upstream, because the fork passes upstream's own generator check and tests (`check.sh`, `upstream-checks`), apart from the two [known upstream test failures](#known-upstream-test-failures) that `check.sh` pins.

## Install and update

On any machine, macOS, Linux, or Windows, with [bun](https://bun.sh) and git, in a clone of this fork:

```shell
bun tools/devin/update.mjs install
```

It installs pstack from this fork into Claude Code, Codex, OpenCode 2, Antigravity, and Devin, or updates it there, skips any of them not installed on that machine, and switches an install that still comes from upstream over to the fork. Pass harness ids (`claude codex opencode agy devin`) to limit it, and `-n` to print the steps without running them. It retries a harness whose update fails, since each step starts from the state it finds. On the machine that maintains the fork, `bun tools/devin/update.mjs` runs this after the merge and push ([SOP](#sop)); `bun tools/devin/update.mjs -h` lists the modes. Per runtime it does what upstream's README does, with `xjoker/pstack-devin` in place of `michael-denyer/pstack-claude`:

| Runtime | Install | Update |
|---------|---------|--------|
| Claude Code | `claude plugin marketplace add xjoker/pstack-devin`, then `claude plugin install pstack@pstack-claude` | `claude plugin marketplace update pstack-claude`, then `claude plugin update pstack@pstack-claude` |
| Codex | `codex plugin marketplace add xjoker/pstack-devin`, then `codex plugin add pstack@pstack-claude` | `codex plugin marketplace upgrade pstack-claude` |
| OpenCode 2 | `opencode plugin add 'github:xjoker/pstack-devin#main'` | `opencode plugin update` that spec; on OpenCode 2.2.5, which reports it as not configured, the script drops its package cache and reloads |
| Antigravity | upstream's installer from this checkout: `bun installer/bin/open-pstack.mjs --only agy`, which stages the plugin without `agents/`; then the [Antigravity layer](#the-antigravity-layer) is applied to the staged copy and `agy plugin install` installs it again | the same |
| Devin | `devin plugins install --local ~/Developer/Repos/pstack-devin/plugins/pstack`, which links the checkout, so `main` is live in the next session | nothing; from GitHub instead: `devin plugins install --local xjoker/pstack-devin#plugins/pstack`, then `devin plugins update pstack` |

The marketplace keeps upstream's name, `pstack-claude`, so a machine has either upstream's or this fork's, never both. Other runtimes in upstream's README install the same way with the repository name swapped.

On Devin, skills load as `pstack:<name>` (for example `/pstack:poteto-mode`), and subagent profiles as `pstack:poteto-agent`, `pstack:comment-sicko`, and the two `pstack:thermo-nuclear-*` reviewers. Remove any skills-only pstack install from `~/.agents/skills/` first, or Devin lists every skill twice. To turn off automatic routing on Devin, write `session hook: off` in `~/.config/devin/pstack-models.md`, or set `PSTACK_SESSION_HOOK=off`.

## The Devin layer

Upstream's Claude Code hook never takes effect on Devin (facts F1 and F2 below), and Devin reads hooks only from `hooks/hooks.json` (F3), which Claude Code and MiniMax Code read too. That file keeps upstream's entry unchanged and gains one Devin entry after it. Everything else in the layer is a file upstream does not have:

| File | Purpose |
|------|---------|
| `plugins/pstack/hooks/hooks.json` | Upstream's file plus a last `SessionStart` entry with matcher `""` that runs the Devin adapter. Devin never fires upstream's entry (F1); Claude Code fires both, and the adapter prints nothing there. |
| `plugins/pstack/hooks/devin-session-start.sh`, `devin-context.awk` | Adapter: prints nothing unless `DEVIN_PLUGIN_ROOT` is set, which only Devin sets (F4). On Devin it prints upstream's `session-start-context.md` unchanged, as JSON `additionalContext`, unless the sheet or environment turns routing off. |
| `plugins/pstack/AGENTS.md` | Always-on rule pointing at `devin-tools.md`. Survives compaction and reaches subagents (F7). It opens by scoping itself to Devin, since other runtimes may read a plugin-root `AGENTS.md`. |
| `plugins/pstack/.devin-plugin/plugin.json` | Devin manifest, which wins over `.claude-plugin/plugin.json` (F5). Its version follows upstream. |
| `plugins/pstack/skills/poteto-mode/references/devin-tools.md` | Maps pstack's Claude Code tools, dispatch parameters, and models to Devin's. Upstream's checks scan it like any skill file: it names no path outside the skills tree and no denylisted token from `tools/substitutions.json`. |
| `tools/devin/` | `update.mjs` (sync, push, install), `check.sh`, `probe-devin.sh`, `forks.json` and `forks.mjs` for the [fork ledger](#the-fork-ledger), plus `agy-overlay.mjs` and `agy-overlay.md` for the [Antigravity layer](#the-antigravity-layer), and `upstream-test-exceptions.txt` for the [known upstream test failures](#known-upstream-test-failures). |
| `.devin/skills/` | `sync-upstream` and `devin-compat-audit`, the two procedures below, as skills in this repository. |
| `DEVIN.md` | This file. |

Keep Devin changes in new files, so upstream merges stay conflict-free. `hooks/hooks.json` is the only exception: on a conflict there, take upstream's version and append the Devin entry again. `check.sh` fails when that file, without the Devin entry, differs from upstream's. Every file in the table is declared in the [fork ledger](#the-fork-ledger).

Devin also reads the plugin-root `hooks.json`, which is Antigravity's, and logs `Unrecognized hook content` for it at session start. The warning is harmless.

### Known upstream test failures

Upstream's runtime registry (`tools/runtimes.mjs`) does not list Devin, and `tests/runtime-obligations.test.mjs` checks the tree against it. Two of its tests fail on the Devin layer by design. Neither marks a broken runtime, and making either pass would mean editing an upstream file or dropping a documented feature. `tools/devin/upstream-test-exceptions.txt` names them, and `check.sh` (`obligations`, and `--full` for the whole suite) passes only when the failures are exactly that list: a new failure fails, and so does a listed test that passes again.

| Test | Why it fails on the fork |
|------|--------------------------|
| sheet reader enrolment > every shipped file that names pstack-models.md is a declared reader | `hooks/devin-session-start.sh` reads `~/.config/devin/pstack-models.md` for the `session hook: off` toggle, and no registry row declares it. |
| a declared Windows hook form the hook source lacks > fails a form the row's hooks file was never given | The case counts one fault per `SessionStart` entry in `hooks/hooks.json`, which carries the Devin entry as a second one (F1, F3). A `commandWindows` field on that entry would instead fail Claude Code's declared `unknown` Windows form. |

## The fork ledger

`tools/devin/forks.json` declares every path where this fork differs from upstream, the way upstream's `tools/forks.json` declares each file it forks from Cursor's pstack. Each entry, keyed by repo-relative path, has:

- `kind`: `layer` for the Devin and Antigravity layers, `policy` for a customization of your own.
- `change`: `add`, `modify`, or `delete`. A key ending in `/` covers files the fork adds under that directory.
- `why`: one sentence, read back to you whenever upstream touches the path.

`check.sh` (`containment`) runs `forks.mjs check` against upstream's merge base. It fails on a difference the ledger does not declare, on a `change` the tree contradicts (an `add` that upstream now has too shows as `modify`), and on an entry that matches upstream again, which means upstream absorbed the change or you dropped it: delete the entry.

`update.mjs sync` runs `forks.mjs review` on every merge, and on a conflict before it stops. For each entry upstream changed in the release range it prints the state (`CONFLICT`, `MERGED` cleanly, or `COLLISION` for a path both sides added), the `why`, upstream's diff command, and one command per decision: keep yours, take upstream's (then delete the entry), or merge both by hand. Entries upstream left alone are counted and kept without a prompt. A conflict in a path with no entry is an edit that leaked into an upstream file.

### Where a customization goes

Put each one in the first place that can hold it. Only the last two touch upstream's files, and only those need ledger entries:

1. A workflow change: a playbook under `~/.agents/playbooks/` (every repository) or a repository's `.agents/playbooks/`, which `extends` a bundled playbook and edits steps with `**After**`, `**Before**`, `**Replace**`, or `**In**` plus quoted step text (poteto-mode, Project playbooks). Upstream's `check-playbooks.mjs` reports a quote a later release rewrote.
2. Working style, or role models: a personal `-mode` skill from `/automate-me`, or the `pstack-models.md` sheet from `/setup-pstack`.
3. A new skill or agent: the separate `xjoker/skills` plugin, unless it must ship inside pstack, in which case add it here under its own path with a `policy` `add` entry.
4. A change to upstream's text: edit the file, keep the edit small and in one place, and add a `policy` `modify` entry in the same commit.

## The Antigravity layer

The fork changes Antigravity's copy of pstack at install time only, so no upstream file in this repository changes. `update.mjs install` runs `tools/devin/agy-overlay.mjs` on the copy upstream's installer staged (`${XDG_DATA_HOME:-~/.local/share}/open-pstack/pstack-agy`) and installs that copy again. The script does three things:

- It sets `name: pstack-swarm` in `skills/swarm/SKILL.md` and points its description at `/pstack-swarm`. The folder keeps its name, so every relative link still resolves (A1, A2).
- It appends `tools/devin/agy-overlay.md` to `skills/poteto-mode/references/agy-tools.md`, which every pstack skill tells Antigravity to read. The overlay maps pstack's swarm to `pstack-swarm`, dispatches fan-out through the native swarm with the sheet's model IDs when the `swarm` tool is present (A3), and dispatches headless `agy --model <id>` workers otherwise (A4).
- It widens `agy_model` in `hooks/agy-context.awk`, so the `SessionStart` hook also injects sheet lines that name lowercase model IDs, not only `invoke_subagent` tiers, and adds model IDs to the accepted entries that `hooks/session-start-agy-ignored.md` lists when the hook names a role whose line it ignored. The agent takes models from that injected block, because it cannot read the sheet (A5).

`check.sh` (`agy-overlay`) runs the script on a copy of upstream's files and fails when an anchor moved, a second run changes the result, or the patched hook drops a model-ID line or injects a line that is not one, so `sync-upstream` catches upstream drift before an install does.

| ID | Antigravity behavior (`agy`, checked 2026-12-01) | What the layer does about it |
|----|------------------------------------------------|------------------------------|
| A1 | A plugin skill is named by its frontmatter `name`, not its folder: a probe plugin's `skills/dirname/` with `name: probe-alias` installed as `probe-alias`, `/zzprobe:probe-alias` expanded, and `/zzprobe:dirname` did not. | The rename edits frontmatter only. |
| A2 | Antigravity's built-in `swarm` (`builtin/skills/native_swarm`) and pstack's `swarm` both appear as `swarm` in the app's slash menu. A typed `/swarm` loads the built-in one; `agy -p` expands plugin skills only as `/<plugin>:<name>`. The built-in sets `disable-model-invocation`, so the model's catalog lists only pstack's. | pstack's becomes `pstack-swarm`; a typed `/swarm` stays native. |
| A3 | Inside `/swarm`, `swarm{action:"models"}` lists concrete IDs (Claude, Gemini 4 Carbon, Hydrogen, Neon) and `swarm{action:"add", model}` pins one, also from `agy -p`. The built-in skill pins a model only when the user asked for it. `invoke_subagent` takes only `inherit`, `flash_lite`, `flash`, `pro`. | The overlay treats the user's sheet as that request. |
| A4 | `agy --model <id> --output-format json -p=<prompt>` runs a full agent on that model; `--model` must come before `-p`. A print-mode run wrote a file and ran a command under the user's permission settings. | The overlay's headless channel. |
| A5 | Antigravity blocks agent tools from `~/.gemini/config/pstack-models.md`; the plugin's `SessionStart` hook reads it and injects role lines whose entries are tiers or `inherit-parent`/`auto` (upstream v0.9.173, #619; not reproduced here). | The overlay widens the hook to model IDs and points the agent at the injected block. |

## SOP

| When | Run | Result |
|------|-----|--------|
| Weekly, or for a specific upstream release | `bun tools/devin/update.mjs [tag]` on the machine that maintains the fork (it needs bun, git, node for upstream's tests, and sh, which Git for Windows ships); when it stops on a conflict or a failing check, `/sync-upstream` in a Devin session in this repository (in another agent, ask it to follow `.devin/skills/sync-upstream/SKILL.md`), then rerun it | `main` = upstream's latest release + the Devin layer, passing upstream's checks, pushed after your approval, and every local install updated |
| `devin --version` differs from the audited version below, or `check.sh --e2e` fails | `/devin-compat-audit` | The facts ledger, `devin-tools.md`, and the adapter match the installed Devin |

`update.mjs` refuses to merge while the installed Devin differs from the audited version, so an audit always comes first.

Run the `devin` CLI from scripts with a clean environment (F8). The first CLI command after `devin auth login` can add a managed PATH block to `~/.bashrc`.

## Devin facts this layer depends on

Audited Devin CLI: 3000.17.27 (2026-12-24)

`tools/devin/probe-devin.sh` rechecks every fact with an ID starting with F, against a throwaway plugin, and exits non-zero when one no longer holds. Facts starting with D come from Devin's documentation (`devin-cli` skill, or the docs folder inside the Devin app) and are re-read during an audit.

| ID | Devin behavior | What the layer does about it |
|----|----------------|------------------------------|
| F1 | A `SessionStart` hook's `matcher` is not matched against the session `source`. Upstream's `startup\|resume\|clear\|compact` never fires; `""` fires, with `source` on stdin. | `hooks.json` uses `""`. |
| F2 | `SessionStart` plain stdout does not reach the agent; JSON `hookSpecificOutput.additionalContext` does. | The adapter prints JSON. |
| F3 | A plugin's `hooks/hooks.json` loads; a `hooks` field in `.devin-plugin/plugin.json` is ignored. Devin's plugin docs describe that field, with an `exclusive` form that skips `hooks/hooks.json`, but 3000.17.27 ignores its string, array, and `exclusive` forms. When the probe's F3 fails, move the Devin entry to a file of its own behind the `exclusive` form and restore upstream's `hooks/hooks.json`. | `hooks/hooks.json` is replaced. |
| F4 | Plugin hooks receive `DEVIN_PLUGIN_ROOT`, `PLUGIN_ROOT`, and `CLAUDE_PLUGIN_ROOT`, also expanded in the command string. | The command uses `${DEVIN_PLUGIN_ROOT}`. |
| F5 | `.devin-plugin/plugin.json` takes precedence over `.claude-plugin/plugin.json`. | The Devin manifest names the plugin. |
| F6 | Plugin agents register as `<plugin>:<agent>` profiles; the `skill` tool accepts `<plugin>:<skill>`, and skill lists also show the bare name. | `devin-tools.md` maps `subagent_type` to those profiles and requires `pstack:` skill names. |
| F7 | A plugin-root `AGENTS.md` is an always-on rule in the main session and in subagents. `SessionStart` context does not reach subagents (the probe's INFO line). | The pointer to `devin-tools.md` lives there, and kickoffs carry the skill paths. |
| F8 | Inside a Devin agent shell the CLI reports "Not logged in"; with `env -i` and a minimal PATH it uses the stored login. | Scripts run the CLI with `env -i`. |
| F9 | A skill whose frontmatter sets `disable-model-invocation: true` is missing from the model's skill list, and the `skill` tool reports it not found, although `plugins info` lists it as a slash command. Typing that slash command in `devin -p` did not load it either (2026-12-01); the interactive interface is untested. | `devin-tools.md` Per-skill notes tells `automate-me` to leave the key out of skills written for Devin. |
| D1 | `run_subagent` takes a profile, not a model or effort. `subagent_general` runs on the parent's model; `subagent_explore` and custom profiles without `model` run on the default subagent model (`agent.subagent_model` overrides it). | `devin-tools.md` Model names |
| D2 | Subagents cannot start subagents unless their profile sets `max-nesting`; background subagents get only already-approved tools; `ask_user_question` is never given to subagents. | `devin-tools.md` Subagent policy |
| D3 | Context injection is documented for `SessionStart`, `UserPromptSubmit`, and `PostToolUse` only. `/clear` starts a new session. | `devin-tools.md` Session routing hook |
| D4 | Project skills live in `.devin/skills/`, personal skills in `~/.config/devin/skills/`; Devin also reads `.claude/skills/`, `CLAUDE.md`, and `AGENTS.md`. | `devin-tools.md` driver and per-skill tables |
