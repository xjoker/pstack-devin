---
name: devin-compat-audit
description: Re-learn how the installed Devin loads plugins, hooks, rules, skills, and subagents, re-prove the facts the pstack Devin layer depends on, and fix the layer where Devin moved. Use for /devin-compat-audit, after a Devin update, when sync-upstream refuses to start on a Devin version change, or when check.sh --e2e fails.
---

# Devin compatibility audit

Goal: every fact in [DEVIN.md](../../../DEVIN.md)'s ledger holds for the installed Devin, `devin-tools.md` and the adapter match those facts, and DEVIN.md records the version you audited.

1. Read what changed. Run `devin --version`, then read the Devin documentation, through the `devin-cli` skill or the docs folder it names. Read the changelog entries newer than the audited version in DEVIN.md, and in full these pages: `extensibility/plugins/overview`, `extensibility/hooks/overview`, `extensibility/hooks/lifecycle-hooks`, `extensibility/skills/overview`, `extensibility/skills/creating-skills`, `extensibility/rules`, `subagents`, `reference/configuration/read-config-from`. List every statement that touches a ledger fact, or anything `devin-tools.md` maps: tool names, `run_subagent` parameters, profiles and their models, permissions in background subagents, hook events, matchers, and output fields, plugin layout and manifest fields, rule loading, and skill naming.
2. Run `tools/devin/probe-devin.sh`. It installs a throwaway plugin, starts a Devin session against it, prints each F fact as PASS or FAIL with what it observed, and removes the plugin. A FAIL means Devin's behavior changed; the docs from step 1 usually say how.
3. For each changed fact, fix the layer at the narrowest place: `hooks/hooks.json` and the adapter for F1 to F4, `.devin-plugin/plugin.json` for F5, `devin-tools.md` for F6 and the D facts, `plugins/pstack/AGENTS.md` for F7, the scripts' CLI invocation for F8. When Devin gains something the layer works around (a matcher on `source`, plain-text injection, a manifest `hooks` field, per-dispatch models), remove the workaround instead of keeping both paths, and move the change out of upstream files where that becomes possible.
4. Update the probe when a fact changes shape, so it keeps testing what the layer relies on. Add a fact, with an F probe or a D doc reference, for any new Devin behavior the layer starts depending on.
5. Rewrite the ledger rows to match, set `Audited Devin CLI:` to the version from step 1 and today's date, then run `tools/devin/check.sh` and `tools/devin/check.sh --e2e`.
6. Show the user which facts changed and the layer edits, commit them, and push only after they approve. If upstream also has new commits, run the `sync-upstream` skill next.
