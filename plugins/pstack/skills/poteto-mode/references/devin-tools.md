# Devin tool mapping for pstack

pstack skills are written in Claude Code tool language (the `Skill` tool, the `Agent` tool, `AskUserQuestion`, Claude model names). On Devin (the CLI and Devin Desktop) the skills are the same files, installed as the `pstack` plugin from the [pstack-devin](https://github.com/xjoker/pstack-devin) fork. Read this when a pstack skill names a Claude tool, a dispatch parameter, a driver or bundled skill, a transcript location, or a model. This file is Devin-specific.

## Tool actions

| pstack / Claude action | Devin equivalent |
|------------------------|------------------|
| Read a file (`Read`) | `read` |
| Create a file (`Write`) / edit a file (`Edit`) | `write` / `edit` |
| Run a shell command (`Bash`) | `exec`. A command still running at its timeout moves to the background; read it with `get_output` and stop it with `kill_shell`. |
| Search file contents (`Grep`) / find files (`Glob`) | `grep` / the file-name glob tool (`glob`, listed as `find_file_by_name` in Devin Desktop) |
| Fetch a URL (`WebFetch`) / search the web (`WebSearch`) | `webfetch` / `web_search` |
| Invoke a skill (the `Skill` tool, `/command`) | `skill` with `skill: "pstack:<name>"`. Always use the `pstack:` name: Devin also lists plugin skills by bare name, and a bare name can resolve to an unrelated skill of the same name. The result names the skill's absolute `Source` path. |
| Read a principle leaf (the **principle-<title>** skill) | `skill` with `pstack:principle-<title>`, or `read` the leaf at `<poteto-mode-dir>/../principle-<title>/SKILL.md`. |
| Dispatch a subagent (the `Agent` tool) | `run_subagent`; see [Subagent policy](#subagent-policy). |
| Dispatch N parallel subagents in one turn | N background `run_subagent` calls (its boolean background parameter set to true) in one response |
| Wait for a subagent result (`TaskOutput`) | A background subagent's result arrives as a completion notification. To wait for it, call `read_subagent` with `block: true`; its timeout is capped at 600 seconds, so a longer wait takes repeated calls. |
| Continue or steer a subagent (`SendMessage`) | `run_subagent` with `resume` set to the agent ID and the new instructions in `task`. Only a completed, failed, or cancelled subagent resumes, and it resumes in the foreground. No tool messages a subagent that is still running. |
| Stop a subagent (`TaskStop`) | Devin gives the agent no stop tool, and interrupting your turn parks subagents instead of stopping them. Ask the user to cancel it from the subagent panel. Until `read_subagent` reports it finished or cancelled, treat it as a live writer. |
| Track tasks (the todolist; `TaskCreate` / `TaskUpdate`, or `TodoWrite`) | `todo_write`. Each call replaces the whole list; keep exactly one item `in_progress`. |
| Ask the human a fixed-choice question (`AskUserQuestion`) | `ask_user_question`: 1 to 4 questions of 2 to 4 options each; Devin adds an "Other" free-text option. The user can skip a question; treat a skip as the decision left to you. Subagents never get this tool. |
| Schedule a self-paced re-invocation (`ScheduleWakeup`, `CronCreate`, the `loop` skill) | Devin has no scheduler or wake-up tool. Wait inside the turn (`read_subagent` or `get_output` with a timeout, or a bounded `sleep` through `exec`), or end the turn and name the next check for the user to trigger. |
| Read this workspace's session transcripts (Claude Code's `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<encoded-cwd>/`) | Devin does not write Claude Code transcripts. Never read that directory as this session's history. Work from the conversation in your context and from git state, and treat older Devin history as unavailable. |
| Locate the Autopilot program store (`~/.claude/orchestrate/<slug>/`) | Use `pstack/orchestrate/<slug>/` under the Git common directory that [Resume storage](resume-storage.md) uses, for both the objective and the decision trail, so linked worktrees share the same store. |
| List MCP servers (`.mcp.json`, `claude mcp list`) | `mcp_list_servers`, then `mcp_list_tools` for a server before any `mcp_call_tool` on it |

When the session has no `run_subagent` (subagents turned off in settings, or the admin's default subagent model set to None), the fan-out skills degrade to a labeled sequential pass, and a required independent review stays blocked, as poteto-mode's [Subagents](../SKILL.md#subagents) section says.

## Subagent policy

poteto-mode's Subagents section sets Claude-specific defaults (`subagent_type: "pstack:poteto-agent"`, `run_in_background: true`, an explicit `model`). On Devin:

- `subagent_type` maps to `profile`. The plugin registers four profiles: `pstack:poteto-agent`, `pstack:comment-sicko`, `pstack:thermo-nuclear-review-subagent`, and `pstack:thermo-nuclear-code-quality-review-subagent`. Claude's `general-purpose` maps to `subagent_general`, which has full tools and runs on the parent's model. Read-only exploration maps to `subagent_explore`, which cannot edit files or fetch arbitrary URLs.
- `run_in_background: true` maps to setting `run_subagent`'s boolean background parameter to true. The `Agent` call's `description` maps to `title` and its `prompt` to `task`.
- A background subagent can use only tools already approved in this session; Devin denies the rest without asking. When a run fails on a denied tool, resume it, which runs it in the foreground where the user can approve the tool.
- Subagents cannot start subagents: `run_subagent` is unavailable inside the built-in and `pstack:*` profiles, so only the root chat fans out.
- Every kickoff still opens with the worker.md line that poteto-mode requires, followed by the absolute paths of poteto-mode's `SKILL.md` and of this file. The `skill` tool's `Source` line gives the poteto-mode path. Devin starts subagents with the always-on rules, not with the session-start routing context.
- `isolation: "worktree"` has no equivalent. For each writer, create a worktree from the intended base (`git worktree add -b <delegate-branch> <path> <base-sha>`), check its HEAD, and put its absolute path in the brief.
- A `sidekick` tool, when the session has one, is Devin's single persistent delegate, not a pstack subagent type. It can take a playbook's implementation step, with its brief opening with the worker.md line. Each independent worker, panel seat, or reviewer still needs its own `run_subagent`: one persistent agent cannot be N independent workers, or an independent reviewer of its own work.

## Model names

`run_subagent` takes a profile and no model or effort. No pstack-models sheet line, `@level` suffix, or Claude model name reaches a dispatch, so skip the model and effort steps, and say once that the dispatch set neither, as poteto-mode's fallback chain ends in omitting `model`. The model behind each profile:

- `subagent_general` runs on the parent chat's model.
- `subagent_explore` and the `pstack:*` profiles run on Devin's default subagent model. A server-side router picks it at spawn time unless an admin pins one or `agent.subagent_model` in `~/.config/devin/config.json` sets it.

Diverse-model panels (`arena`, `interrogate`) cannot choose models here. Split the seats between the `pstack:*` profiles and `subagent_general`, which can still resolve to the same model, and say in the verdict that models were not selectable per seat. Run arena's cross-family Phase C only when the judge's and the winner's models are known to differ; otherwise report the check as skipped. The `strongest judgment` exception is not selectable; report it as unavailable.

Sheets written for other runtimes, such as `~/.claude/pstack-models.md` or a Cursor rules file, can appear in a Devin session as imported rules. Their slugs belong to those runtimes and do not apply here.

## Session routing hook

The plugin's Devin `SessionStart` hook injects the Claude Code plugin's routing instruction unchanged, as JSON `additionalContext`, when a session starts or resumes; `/clear` starts a new session, so it runs again. Devin documents context injection only for `SessionStart`, `UserPromptSubmit`, and `PostToolUse`, so nothing re-injects the instruction after compaction; if it is gone, invoke `pstack:poteto-mode` explicitly. The plugin's always-on rule, `AGENTS.md` at the plugin root, carries only the pointer to this file, which compaction keeps. The hook reads `session hook` from `${XDG_CONFIG_HOME:-~/.config}/devin/pstack-models.md`. A `session hook: off` line, or `PSTACK_SESSION_HOOK=off` in the environment Devin gives the hook, turns injection off; the pointer rule stays.

## Driver and bundled skills pstack references

| Skill or driver named in pstack | On Devin |
|---------------------------------|----------|
| `run` (drive a CLI, TUI, server, or app to see a change work) | Devin has no `run` skill. Run the app yourself through `exec` and observe the real output. |
| Project `verify` skill at `.claude/skills/verify/` | `.devin/skills/verify/`. Devin also reads `.claude/skills/`, so an existing one there still loads. |
| Project UI driver | Drive the UI with whatever automation the project has. In Devin Desktop, `browser_preview` opens the user's browser on a running server, and the user can send you DOM or console captures; it does not let you drive the page. Never claim done without observing the artifact. |
| `plugin-dev:skill-development` (Claude's SKILL.md authoring guidance) | The built-in `devin-cli` skill, which documents Devin's skill, rule, hook, and plugin formats |
| `CLAUDE.md` | Devin reads it, and `AGENTS.md`, as always-on rules. Prefer `AGENTS.md` for new rules. |

## Per-skill notes

| Skill | On Devin |
|-------|----------|
| `setup-pstack` | Only the `session hook` line has an effect. Skip steps 1, 3, 5, and 7 (models, effort, validation, include line), and write `${XDG_CONFIG_HOME:-~/.config}/devin/pstack-models.md` with the heading and one `session hook: on` or `session hook: off` line. A new session picks it up. |
| `arena`, `interrogate`, `swarm`, `thermos`, `no-comments`, `how`, `why`, `teach`, `reflect`, `maintain-verification-skill` | Fan-out is N background `run_subagent` calls in one response; models follow [Model names](#model-names) above. |
| `no-comments`, `thermos` | Use the `pstack:comment-sicko` and `pstack:thermo-nuclear-*` profiles. |
| `create-verification-skill`, `create-formal-verification-skill`, `maintain-verification-skill`, `maintain-formal-verification-skill` | Project skills live in `.devin/skills/<name>/`. |
| `reflect` | Never edit the installed plugin under `~/.local/share/devin/cli/plugins_cache/`; `devin plugins update` replaces it. Propose pstack edits against the pstack-devin repository when they are Devin-only, and upstream at pstack-claude otherwise. Personal skills live in `~/.config/devin/skills/<skill>/`. |
| `recall`, `show-me-your-work`, `automate-me`, Session pickup, Eval | Use the transcript row in Tool actions. Report a transcript audit as unavailable instead of reading another runtime's history. |
| `automate-me` | Leave `disable-model-invocation` out of the generated `-mode` skill's frontmatter. Devin drops a skill with that key from the model's skill list, and typing its slash command does not load it either, so the mode skill would never run. The narrow `description` that step names, the user's name and `/<handle>-mode`, is what keeps the skill off ordinary turns on Devin. A personal mode skill goes in `~/.config/devin/skills/<handle>-mode/`. |
| `babysit`, Autonomous run, Autopilot | Use the wake-up row in Tool actions. The run lasts as long as the turn. |
| Worktree cleanup (`worktree-audit.mjs`) | The audit reads Claude Code, Codex, and Pi transcripts and cannot see Devin chats. Treat its last-chat signal as missing for worktrees Devin used. |

## Vendored scripts

The `skills/poteto-mode/scripts/` tools (the `watch-pr` watcher, `worktree-audit.mjs`) and the statechart scripts run unchanged; invoke them through `exec`. They need `bun`, `node`, and `gh`, as on Claude Code.
