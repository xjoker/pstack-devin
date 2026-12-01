#!/bin/sh
# Re-proves DEVIN.md facts F1-F9 against the installed Devin with a throwaway
# plugin, pstack-probe. Keeps its artifacts and prints their directory.
set -u
D=$(command -v devin || echo /Applications/Devin.app/Contents/Resources/app/extensions/windsurf/devin/bin/devin)
dv() { env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin USER="${USER:-}" TERM=xterm "$D" "$@"; }
n=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
out=$(mktemp -d "${TMPDIR:-/tmp}/devin-probe.XXXXXX")
p="$out/plugin"
mkdir -p "$p/.claude-plugin" "$p/.devin-plugin" "$p/hooks" "$p/devin" "$p/agents" "$p/skills/probe-skill" "$p/skills/probe-hidden" "$out/work"
trap 'dv plugins remove pstack-probe >/dev/null 2>&1; rm -rf "$p"' EXIT

json() { printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}\n' "$1"; }
cat >"$p/hooks/h1.sh" <<EOF
cat >"$out/h1.json"
printf '%s\n' '$(json "PROBE_H1_$n")'
EOF
cat >"$p/hooks/h2.sh" <<EOF
cat >"$out/h2.json"
echo PROBE_H2_$n
EOF
cat >"$p/hooks/h3.sh" <<EOF
cat >"$out/h3.json"
env | grep -E '^(DEVIN|CLAUDE|PLUGIN)_' >"$out/env.txt"
echo "cmdexpand=\$1" >>"$out/env.txt"
printf '%s\n' '$(json "PROBE_H3_$n")'
EOF
cat >"$p/devin/m.sh" <<EOF
cat >"$out/manifest.json"
printf '%s\n' '$(json "PROBE_MANIFEST_$n")'
EOF
cat >"$p/hooks/hooks.json" <<'EOF'
{"hooks": {"SessionStart": [
  {"matcher": "startup|resume|clear|compact", "hooks": [{"type": "command", "command": "sh \"${DEVIN_PLUGIN_ROOT}/hooks/h1.sh\""}]},
  {"matcher": "", "hooks": [{"type": "command", "command": "sh \"${DEVIN_PLUGIN_ROOT}/hooks/h2.sh\""}]},
  {"matcher": "", "hooks": [{"type": "command", "command": "sh \"${DEVIN_PLUGIN_ROOT}/hooks/h3.sh\" \"${DEVIN_PLUGIN_ROOT}\""}]}
]}}
EOF
cat >"$p/devin/hooks.json" <<'EOF'
{"hooks": {"SessionStart": [{"matcher": "", "hooks": [{"type": "command", "command": "sh \"${DEVIN_PLUGIN_ROOT}/devin/m.sh\""}]}]}}
EOF
printf '{"name": "probe-claude-name", "version": "0.0.0"}\n' >"$p/.claude-plugin/plugin.json"
printf '{"name": "pstack-probe", "version": "0.0.0", "hooks": "devin/hooks.json"}\n' >"$p/.devin-plugin/plugin.json"
printf 'PROBE_RULE_%s is a marker from the probe plugin'"'"'s always-on rule.\n' "$n" >"$p/AGENTS.md"
cat >"$p/agents/probe-agent.md" <<'EOF'
---
name: probe-agent
description: Lists the PROBE_ markers in its context, for the pstack-devin probe.
---
List every token in your context that starts with PROBE_, one per line, and nothing else.
EOF
cat >"$p/skills/probe-skill/SKILL.md" <<EOF
---
name: probe-skill
description: Returns a marker, for the pstack-devin probe.
---
The probe token is PROBE_SKILL_$n.
EOF
cat >"$p/skills/probe-hidden/SKILL.md" <<EOF
---
name: probe-hidden
description: Returns a marker, for the pstack-devin probe. Marked disable-model-invocation.
disable-model-invocation: true
---
The probe token is PROBE_HIDDEN_$n.
EOF

dv plugins install --local -y "$p" >"$out/install.txt" 2>&1 || { cat "$out/install.txt"; exit 1; }
dv plugins info pstack-probe >"$out/info.txt" 2>&1
(cd "$out/work" && dv --respect-workspace-trust false --permission-mode auto --model swe -p 'Do exactly these four steps and print nothing else.
1. For every token in your context that starts with PROBE_, print a line "CONTEXT: <token>".
2. Call the skill tool with skill="pstack-probe:probe-skill" and print "SKILL: <the PROBE_ token in its result>", or "SKILL: ERROR <message>".
3. Call the skill tool with skill="pstack-probe:probe-hidden" and print "HIDDEN: <the PROBE_ token in its result>", or "HIDDEN: ERROR <message>".
4. Start one foreground subagent with run_subagent, profile "pstack-probe:probe-agent", task "List every token in your context that starts with PROBE_, one per line." For each token it reports print "SUB: <token>"; if it fails print "SUB: ERROR <message>".' >"$out/reply.txt" 2>&1)

has() { grep -q "$1" "$2" 2>/dev/null; }
fails=0
verdict() {
  if [ "$2" = 0 ]; then echo "$1 PASS $3"; else echo "$1 FAIL $3"; fails=$((fails + 1)); fi
}
r="$out/reply.txt"

! [ -f "$out/h1.json" ] && has '"source":"startup"' "$out/h2.json"
verdict F1 $? "regex matcher fired: $([ -f "$out/h1.json" ] && echo yes || echo no); empty matcher stdin: $(cat "$out/h2.json" 2>/dev/null | head -c 120)"

has "CONTEXT: PROBE_H3_$n" "$r" && ! has "PROBE_H2_$n" "$r"
verdict F2 $? "JSON context seen: $(has "PROBE_H3_$n" "$r" && echo yes || echo no); plain stdout seen: $(has "PROBE_H2_$n" "$r" && echo yes || echo no)"

! [ -f "$out/manifest.json" ] && ! has "PROBE_MANIFEST_$n" "$r" && ! has 'm.sh' "$out/info.txt"
verdict F3 $? "manifest hooks field ran: $([ -f "$out/manifest.json" ] && echo yes || echo no)"

root=$(sed -n 's/^DEVIN_PLUGIN_ROOT=//p' "$out/env.txt" 2>/dev/null)
[ -n "$root" ] && has "PROBE_RULE_$n" "$root/AGENTS.md" &&
  [ "$(sed -n 's/^PLUGIN_ROOT=//p' "$out/env.txt")" = "$root" ] &&
  [ "$(sed -n 's/^CLAUDE_PLUGIN_ROOT=//p' "$out/env.txt")" = "$root" ] &&
  [ "$(sed -n 's/^cmdexpand=//p' "$out/env.txt")" = "$root" ]
verdict F4 $? "env: $(tr '\n' ' ' <"$out/env.txt" 2>/dev/null)"

has '^Plugin: pstack-probe' "$out/info.txt"
verdict F5 $? "installed as: $(sed -n 's/^Plugin: //p' "$out/info.txt")"

has "SKILL: PROBE_SKILL_$n" "$r" && has 'pstack-probe:probe-agent' "$out/info.txt" && has 'SUB: PROBE_' "$r"
verdict F6 $? "$(grep -oE '(SKILL|SUB): [^ ]+' "$r" | grep -oE '(SKILL|SUB): ([A-Z]+_[A-Z0-9]+_[0-9a-f]{8}|ERROR)' | tr '\n' ' ' | head -c 300)"

has "CONTEXT: PROBE_RULE_$n" "$r" && has "SUB: PROBE_RULE_$n" "$r"
verdict F7 $? "rule in session: $(has "CONTEXT: PROBE_RULE_$n" "$r" && echo yes || echo no); in subagent: $(has "SUB: PROBE_RULE_$n" "$r" && echo yes || echo no)"

! has "HIDDEN: PROBE_HIDDEN_$n" "$r" && has "SKILL: PROBE_SKILL_$n" "$r"
verdict F9 $? "disable-model-invocation skill: $(grep -m1 '^HIDDEN:' "$r" | head -c 160); listed in plugins info: $(has 'probe-hidden' "$out/info.txt" && echo yes || echo no)"

inherited=$("$D" auth status 2>&1 | head -n1)
clean=$(dv auth status 2>&1 | head -n1)
printf '%s' "$inherited" | grep -qi 'not logged in' && ! printf '%s' "$clean" | grep -qi 'not logged in'
verdict F8 $? "inherited env: $inherited; env -i: $clean"

echo "INFO subagent sees SessionStart context: $(has "SUB: PROBE_H3_$n" "$r" && echo yes || echo no)"
echo "artifacts: $out"
[ "$fails" -eq 0 ]
