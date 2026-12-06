---
name: sync-upstream
description: Merge upstream michael-denyer/pstack-claude into this Devin fork, re-check the Devin layer and upstream's own checks, push after approval, and update every local pstack install (Claude Code, Codex, OpenCode 2, Antigravity, Devin). Use for /sync-upstream, "sync upstream", "follow upstream", or the weekly pstack-devin refresh.
---

# Sync upstream

Goal: `main` equals upstream `main` plus the Devin layer that [DEVIN.md](../../../DEVIN.md) lists, it passes upstream's generator check and tests, and every local install runs it.

`bun tools/devin/update.mjs [tag]` runs the mechanical path in one go: steps 1, 4 (`--full`), 5 (it asks before pushing; `-y` skips the question), and 6, retrying network steps. It stops at the first conflict or failing check; settle it with the steps below, then rerun it. Step 3's review of the paths it lists is still yours: do it before answering the push question. In an agent session, run the steps one at a time instead, so the push waits for the user.

1. Run `bun tools/devin/update.mjs sync <tag>` from the repository root, with `<tag>` the latest upstream release (`gh release list -R michael-denyer/pstack-claude -L 1`), since the fork follows releases, not every upstream commit. Without a tag it merges `upstream/main`. It refuses to start when the installed Devin differs from the audited version in DEVIN.md; then run the `devin-compat-audit` skill first and come back. Otherwise it fetches `upstream`, merges that release into `main` as one merge commit with the Devin manifest's version stamped to upstream's, runs `tools/devin/check.sh`, and prints the upstream paths changed since the last merge that need a Devin review. It stops at the first failure and never pushes.
2. On a merge conflict, the script stops with the merge in progress.
   - In `plugins/pstack/hooks/hooks.json`, take upstream's version and append the Devin entry again as the last `SessionStart` entry (`git show HEAD:plugins/pstack/hooks/hooks.json` has it). Then read upstream's change to that file and to `hooks/session-start.sh`. If it changes the hook contract (what the hook prints, which sheet line it honors, which context file it injects), port that change into `hooks/devin-session-start.sh` and `hooks/devin-context.awk`.
   - In any other file, follow the fork review the script printed (DEVIN.md, The fork ledger). Show the user each `CONFLICT` with its `why` and ask which of its commands to run: keep yours, take upstream's (then delete the entry), or merge both. An `[undeclared]` conflict is an edit that leaked into an upstream file: take upstream's and move the edit into a file of its own, or declare it.
   - Finish the merge with `git commit --no-edit`, then rerun the script; it continues from the merged state.
3. Go through the fork review the script printed after the merge. For each `MERGED` or `COLLISION` entry, read the merged file against its `why` and show the user any entry whose reason no longer holds, with its commands. If `check.sh` reports an entry that matches upstream now, upstream absorbed it: delete the entry. Then review each path the script lists, and fix `plugins/pstack/skills/poteto-mode/references/devin-tools.md` or the adapter in a commit after the merge:
   - `hooks/session-start-context.md`, `hooks/session-start.sh`: the routing text and the hook contract. The adapter injects the context file unchanged, so a text change needs nothing; a contract change does.
   - `skills/poteto-mode/SKILL.md`, sections Platform Adaptation, Non-negotiables, and Subagents: new dispatch defaults or required kickoff lines.
   - `agents/`: each agent is a `pstack:<name>` profile on Devin, and devin-tools.md names every one.
   - `skills/poteto-mode/references/*-tools.md`: a row another runtime's mapping gained can name a tool category devin-tools.md lacks.
   - Any new Claude tool name or `Agent` parameter in the skills. `check.sh` fails on known names missing from devin-tools.md; read the diff for names it does not know.
   - A new plugin-root `AGENTS.md`, `rules/`, or hooks file upstream adds: Devin loads it, so decide whether it conflicts with the Devin layer.
4. Rerun `tools/devin/check.sh` until it passes. Its `upstream-checks` step runs upstream's `bun tools/generate.mjs --check` and the tests covering files the layer touches; a failure there names a Devin-layer file that breaks another runtime, so fix the Devin file, never upstream's test. Before pushing, run the whole suite once with `tools/devin/check.sh --full` (about six minutes); its `full-suite` step passes when the only failures are the ones `tools/devin/upstream-test-exceptions.txt` lists (DEVIN.md, Known upstream test failures).
5. Show the user the upstream version change, the Devin-layer edits, and the check output. Push only after they approve: `git push origin main`.
6. After the push, run `bun tools/devin/update.mjs install`. It updates pstack from this fork in Claude Code, Codex, OpenCode 2, Antigravity, and Devin, switching any install still on upstream. Then run `tools/devin/check.sh --e2e`. It asks a fresh Devin session whether the routing instruction and the pointer rule reached its context. A failure there with a passing static check means Devin's behavior moved: run the `devin-compat-audit` skill.

The tools run the `devin` CLI with a clean environment and a minimal PATH, because inside a Devin agent shell the CLI reports "Not logged in" (DEVIN.md, F8). Do the same for any `devin` command you run by hand.
