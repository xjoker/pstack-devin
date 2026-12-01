# pstack on Devin

This rule applies only in a Devin session, where tools such as `run_subagent` and `exec` exist; in any other runtime, ignore it and use that runtime's own pstack mapping.

pstack skills are written for Claude Code. On Devin, map their tool names (`Skill`, `Agent`, `AskUserQuestion`, `TaskCreate`), dispatch parameters, and Claude model names through `references/devin-tools.md` in the `pstack:poteto-mode` skill's directory; the `skill` tool's `Source` line gives that directory. Read it before the first pstack step that dispatches a subagent, asks a fixed-choice question, tracks tasks, or names a model. Invoke pstack skills by their `pstack:` names, because a bare name can resolve to an unrelated skill of the same name.
