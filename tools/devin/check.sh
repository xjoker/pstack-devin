#!/bin/sh
# Checks the Devin layer against DEVIN.md. --full also runs upstream's whole
# test suite; --e2e also asks a fresh Devin session, through the installed
# plugin, what reached its context.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 1
command -v node >/dev/null || { echo "check.sh: node is required" >&2; exit 1; }
P=plugins/pstack
R="$PWD/$P"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0

check() {
  name=$1
  shift
  if msg=$("$@" 2>&1); then echo "ok   $name"; else echo "FAIL $name: $msg"; fails=$((fails + 1)); fi
}

# Runs the hook at plugin root $1 the way Devin does, with an empty home.
hook() {
  root=$1
  shift
  env -i HOME="$tmp/home" PATH=/usr/bin:/bin "$@" sh "$root/hooks/devin-session-start.sh" </dev/null
}

c_manifest() {
  node -e '
const fs = require("fs"), [d, c] = process.argv.slice(1).map(f => JSON.parse(fs.readFileSync(f, "utf8")));
const die = m => { console.log(m); process.exit(1); };
if (d.name !== "pstack") die(`.devin-plugin name is ${d.name}, want pstack`);
if (d.version !== c.version) die(`.devin-plugin version ${d.version} differs from upstream ${c.version}; sync-upstream.sh stamps it`);
' "$P/.devin-plugin/plugin.json" "$P/.claude-plugin/plugin.json"
}

# hooks/hooks.json is upstream's file plus one Devin entry. Upstream's entry
# stays unchanged for Claude Code and MiniMax Code; Devin never fires it (F1).
c_hooks() {
  git show "$(git merge-base HEAD upstream/main):$P/hooks/hooks.json" >"$tmp/upstream-hooks.json" 2>/dev/null ||
    { echo "cannot read upstream's hooks/hooks.json; fetch upstream"; return 1; }
  node -e '
const fs = require("fs"), [mine, up] = process.argv.slice(1).map(f => JSON.parse(fs.readFileSync(f, "utf8")));
const want = "sh \"${CLAUDE_PLUGIN_ROOT}/hooks/devin-session-start.sh\"";
const isDevin = g => g.matcher === "" && g.hooks.length === 1 && g.hooks[0].type === "command" && g.hooks[0].command === want;
const s = (mine.hooks || {}).SessionStart || [];
const devin = s.filter(isDevin);
const rest = { ...mine, hooks: { ...mine.hooks, SessionStart: s.filter(g => !isDevin(g)) } };
if (devin.length !== 1 || !isDevin(s[s.length - 1])) { console.log(`want one last SessionStart entry, matcher "", running ${want} (DEVIN.md F1, F2, F4)`); process.exit(1); }
if (JSON.stringify(rest) !== JSON.stringify(up)) { console.log("hooks.json without the Devin entry differs from upstream'"'"'s; take upstream'"'"'s and re-append the Devin entry"); process.exit(1); }
' "$P/hooks/hooks.json" "$tmp/upstream-hooks.json"
}

c_inputs() {
  for f in hooks/session-start-context.md hooks/json.awk skills/setup-pstack/scripts/read-sheet.sh; do
    [ -f "$P/$f" ] || { echo "upstream $f is gone; port the adapter to its replacement"; return 1; }
  done
  grep -q 'function esc(' "$P/hooks/json.awk" || { echo "upstream json.awk lost esc(); devin-context.awk needs it"; return 1; }
}

c_output() {
  mkdir -p "$tmp/home/.config/devin"
  hook "$R" DEVIN_PLUGIN_ROOT="$R" >"$tmp/full.json" || { echo "the hook exited non-zero"; return 1; }
  node -e '
const fs = require("fs"), [out, ctx] = process.argv.slice(1);
const o = JSON.parse(fs.readFileSync(out, "utf8")).hookSpecificOutput || {};
if (o.hookEventName !== "SessionStart") { console.log("hookEventName is not SessionStart"); process.exit(1); }
if (o.additionalContext !== fs.readFileSync(ctx, "utf8").replace(/\n$/, "")) { console.log("additionalContext differs from session-start-context.md"); process.exit(1); }
' "$tmp/full.json" "$P/hooks/session-start-context.md"
}

c_roots() {
  out=$(hook "$R" CLAUDE_PLUGIN_ROOT="$R") || { echo "outside Devin the hook exited non-zero"; return 1; }
  [ -z "$out" ] || { echo "outside Devin (no DEVIN_PLUGIN_ROOT) the hook printed output; Claude Code would get it twice"; return 1; }
  s="$tmp/a b/pstack"
  mkdir -p "$s/skills/setup-pstack"
  cp -R "$P/hooks" "$s/"
  cp -R "$P/skills/setup-pstack/scripts" "$s/skills/setup-pstack/"
  hook "$s" DEVIN_PLUGIN_ROOT="$s" | cmp -s - "$tmp/full.json" || { echo "a plugin root with a space changes the output"; return 1; }
}

# The fork must pass upstream's own generator check and the tests that cover
# files the Devin layer touches, so every other runtime still installs it.
c_upstream() {
  command -v bun >/dev/null || { echo "bun is required (CONTRIBUTING.md)"; return 1; }
  [ -d node_modules ] || bun install --frozen-lockfile >/dev/null 2>&1 || { echo "bun install failed"; return 1; }
  [ -d plugins/node_modules ] || bun install --frozen-lockfile --cwd plugins >/dev/null 2>&1 || { echo "bun install in plugins failed"; return 1; }
  bun tools/generate.mjs --check >"$tmp/gen.txt" 2>&1 || { grep FAIL -A3 "$tmp/gen.txt" | head -20; return 1; }
  bun test tests/session-hook.test.mjs tests/generate.test.mjs tests/generate-checkout.test.mjs tests/claude-config-dir.test.mjs \
    tests/agent-skills.test.mjs tests/sync.test.mjs >"$tmp/test.txt" 2>&1 || { grep -E '^\(fail\)' "$tmp/test.txt" | head -20; return 1; }
}

# Runs bun test with the given arguments and passes when its failures are
# exactly upstream-test-exceptions.txt (DEVIN.md, Known upstream test
# failures): a new failure fails, and so does a listed test that now passes.
known_failures() {
  bun test "$@" >"$tmp/bun.txt" 2>&1
  grep -q '^Ran [0-9]* tests' "$tmp/bun.txt" || { tail -20 "$tmp/bun.txt"; return 1; }
  sed -n 's/^(fail) \(.*\) \[[0-9.]*m\{0,1\}s\]$/\1/p' "$tmp/bun.txt" | sort -u >"$tmp/got.txt"
  sort -u tools/devin/upstream-test-exceptions.txt >"$tmp/want.txt"
  cmp -s "$tmp/got.txt" "$tmp/want.txt" && return 0
  comm -23 "$tmp/got.txt" "$tmp/want.txt" | sed 's/^/new failure: /'
  comm -13 "$tmp/got.txt" "$tmp/want.txt" | sed 's/^/passes now, drop it from upstream-test-exceptions.txt: /'
  return 1
}

# Upstream's runtime registry checks hooks/hooks.json and every file that
# names the model sheet, both of which the Devin layer touches.
c_obligations() { known_failures tests/runtime-obligations.test.mjs; }

c_toggles() {
  s="$tmp/home/.config/devin/pstack-models.md"
  off() {
    out=$(hook "$R" DEVIN_PLUGIN_ROOT="$R" "$@")
    [ "$out" = "{}" ] || { echo "$label: got $(printf '%.60s' "$out")"; return 1; }
  }
  label="session hook: off" && printf 'session hook: off\n' >"$s" && off || return 1
  label="BOM and CRLF sheet" && printf '\357\273\277session hook: off\r\n' >"$s" && off || return 1
  label="UTF-16LE sheet" && { printf '\377\376'; printf 'session hook: off\n' | iconv -f UTF-8 -t UTF-16LE; } >"$s" && off || return 1
  label="PSTACK_SESSION_HOOK=off" && rm -f "$s" && off PSTACK_SESSION_HOOK=off || return 1
  mkdir -p "$tmp/xdg/devin"
  printf 'session hook: off\n' >"$tmp/xdg/devin/pstack-models.md"
  printf 'session hook: on\n' >"$s"
  label="XDG_CONFIG_HOME sheet" && off XDG_CONFIG_HOME="$tmp/xdg" || return 1
  hook "$R" DEVIN_PLUGIN_ROOT="$R" | cmp -s - "$tmp/full.json" || { echo "session hook: on did not inject"; return 1; }
  rm -f "$s"
}

c_pointer() {
  grep -q 'references/devin-tools.md' "$P/AGENTS.md" 2>/dev/null || { echo "$P/AGENTS.md must point at references/devin-tools.md"; return 1; }
  [ -f "$P/skills/poteto-mode/references/devin-tools.md" ] || { echo "devin-tools.md is missing"; return 1; }
}

c_links() {
  node -e '
const fs = require("fs"), path = require("path"), f = process.argv[1];
const bad = [...fs.readFileSync(f, "utf8").matchAll(/\]\(([^)\s]+)\)/g)].map(m => m[1])
  .filter(l => !/^(https?:|mailto:|#)/.test(l))
  .filter(l => !fs.existsSync(path.resolve(path.dirname(f), l.replace(/#.*/, ""))));
if (bad.length) { console.log(`broken links in devin-tools.md: ${bad.join(" ")}`); process.exit(1); }
' "$P/skills/poteto-mode/references/devin-tools.md"
}

# Claude tool names and Agent parameters the skills use, and every Claude tool
# another runtime's mapping table names, must each appear in devin-tools.md.
c_inventory() {
  node -e '
const fs = require("fs"), path = require("path"), P = process.argv[1];
const names = "Agent Task Skill AskUserQuestion TaskCreate TaskUpdate TaskList TaskGet TaskOutput TaskStop TodoWrite SendMessage ScheduleWakeup CronCreate CronList CronDelete Monitor EnterWorktree ExitWorktree NotebookEdit ToolSearch EnterPlanMode ExitPlanMode KillShell BashOutput Bash Read Write Edit Glob Grep WebFetch WebSearch PushNotification RemoteTrigger LSP".split(" ");
const params = ["run_in_background", "subagent_type", "isolation"];
const skip = f => /\/skills\/poteto-mode\/references\/([^/]*-tools|grok)\.md$/.test(f);
const walk = d => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => {
  const p = path.join(d, e.name);
  return e.isDirectory() ? walk(p) : p.endsWith(".md") && !skip(p) ? [p] : [];
});
const text = [...walk(path.join(P, "skills")), ...walk(path.join(P, "agents"))].map(f => fs.readFileSync(f, "utf8")).join("\n");
const refs = path.join(P, "skills/poteto-mode/references");
const map = fs.readFileSync(path.join(refs, "devin-tools.md"), "utf8");
const named = n => new RegExp("`" + n + "[`( ]");
const inTicks = n => new RegExp("`[^`\\n]*\\b" + n + "\\b[^`\\n]*`");
const siblings = fs.readdirSync(refs).filter(f => /-tools\.md$/.test(f) && f !== "devin-tools.md")
  .flatMap(f => [...fs.readFileSync(path.join(refs, f), "utf8").matchAll(/^\|[^|\n]*?`([A-Z][A-Za-z]+)`/gm)].map(m => m[1]));
const missing = [...new Set([
  ...names.filter(n => named(n).test(text) && !named(n).test(map)),
  ...siblings.filter(n => !named(n).test(map)),
  ...params.filter(n => inTicks(n).test(text) && !new RegExp("\\b" + n + "\\b").test(map)),
])];
if (missing.length) { console.log(`devin-tools.md does not map ${missing.join(", ")}, which the skills use or another runtime maps`); process.exit(1); }
' "$P"
}

# The Antigravity layer still finds its anchors in upstream's text, and a
# second run changes nothing (DEVIN.md, Antigravity layer).
c_agy_overlay() {
  a="$tmp/agy"
  for f in skills/swarm/SKILL.md skills/poteto-mode/references/agy-tools.md skills/setup-pstack/scripts/sheet.awk \
    hooks/json.awk hooks/agy-context.awk hooks/session-start-agy.md hooks/session-start-agy-sheet.md; do
    mkdir -p "$a/$(dirname "$f")" && cp "$P/$f" "$a/$f" || return 1
  done
  node tools/devin/agy-overlay.mjs "$a" || return 1
  cp -R "$a" "$tmp/agy-once"
  node tools/devin/agy-overlay.mjs "$a" || return 1
  diff -r "$tmp/agy-once" "$a" >/dev/null || { echo "a second agy-overlay run changed the staged copy"; return 1; }
  grep -qx 'name: pstack-swarm' "$a/skills/swarm/SKILL.md" || { echo "swarm skill not renamed to pstack-swarm"; return 1; }
  [ "$(grep -c '^## Fork additions' "$a/skills/poteto-mode/references/agy-tools.md")" = 1 ] ||
    { echo "agy-tools.md does not carry the fork additions exactly once"; return 1; }
  out=$(printf '%s\n' 'arena runners: claude-opus-5-5-high, pro' 'swarm workers: x"y' |
    PSTACK_HOOKS="$a/hooks" LC_ALL=C awk -v found=1 -f "$a/hooks/json.awk" \
      -f "$a/skills/setup-pstack/scripts/sheet.awk" -f "$a/hooks/agy-context.awk") || return 1
  printf '%s' "$out" | grep -qF 'arena runners: claude-opus-5-5-high, pro' ||
    { echo "the agy hook drops a sheet line naming a model ID"; return 1; }
  ! printf '%s' "$out" | grep -qF 'swarm workers:' || { echo "the agy hook injects a sheet line that is not a model ID"; return 1; }
}

# Devin edits live in files upstream does not have (DEVIN.md, The Devin layer).
c_containment() {
  git rev-parse -q --verify upstream/main >/dev/null ||
    { echo "no upstream/main: git remote add upstream https://github.com/michael-denyer/pstack-claude.git && git fetch upstream"; return 1; }
  base=$(git merge-base HEAD upstream/main)
  stray=$({ git diff --name-status --no-renames "$base"; git ls-files --others --exclude-standard | sed 's/^/A	/'; } |
    while IFS='	' read -r st f; do
      case "$st:$f" in
        (M:$P/hooks/hooks.json | A:DEVIN.md | A:.devin/skills/* | A:tools/devin/* | A:$P/.devin-plugin/* | A:$P/AGENTS.md | \
          A:$P/hooks/devin-session-start.sh | A:$P/hooks/devin-context.awk | A:$P/skills/poteto-mode/references/devin-tools.md) ;;
        (*) printf '%s %s; ' "$st" "$f" ;;
      esac
    done)
  [ -z "$stray" ] || { echo "outside the Devin layer: ${stray}move Devin edits into Devin files and restore upstream's"; return 1; }
}

check manifest c_manifest
check hooks c_hooks
check upstream-inputs c_inputs
check hook-output c_output
check hook-roots c_roots
check hook-toggles c_toggles
check pointer-rule c_pointer
check devin-tools-links c_links
check tool-inventory c_inventory
check agy-overlay c_agy_overlay
check containment c_containment
check upstream-checks c_upstream
check obligations c_obligations

# --full runs upstream's whole suite (about six minutes) under the same rule.
[ "${1:-}" != --full ] || check full-suite known_failures

if [ "${1:-}" = --e2e ]; then
  D=$(command -v devin || echo /Applications/Devin.app/Contents/Resources/app/extensions/windsurf/devin/bin/devin)
  dv() { env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin USER="${USER:-}" TERM=xterm "$D" "$@"; }

  e_installed() {
    info=$(dv plugins info pstack 2>&1) || { echo "pstack is not installed: $info"; return 1; }
    for want in devin-session-start.sh "AGENTS.md (always on)" pstack:poteto-agent pstack:comment-sicko \
      pstack:thermo-nuclear-review-subagent pstack:thermo-nuclear-code-quality-review-subagent; do
      printf '%s\n' "$info" | grep -qF "$want" || { echo "plugins info pstack lacks $want"; return 1; }
    done
    printf '%s\n' "$info" | grep -m1 'source:' >&2
  }

  e_session() {
    mkdir -p "$tmp/work"
    reply=$(cd "$tmp/work" && dv --respect-workspace-trust false --permission-mode auto --model swe -p 'Reply with exactly three lines and nothing else.
Line 1: "ROUTING: " followed by the verbatim first sentence after "You have pstack." in your context, or NONE.
Line 2: "POINTER: " followed by the verbatim sentence starting "Read it before" from your always-on rules, or NONE.
Line 3: call the skill tool with skill="pstack:poteto-mode" without following its instructions, then print "SKILL: " followed by the Source path it reports.' 2>&1)
    printf '%s\n' "$reply" >&2
    printf '%s\n' "$reply" | grep -q '^ROUTING: .*Invoke the `pstack:poteto-mode` skill' || { echo "the routing instruction did not reach the session"; return 1; }
    printf '%s\n' "$reply" | grep -q '^POINTER: .*the first pstack step that dispatches a subagent' || { echo "the AGENTS.md pointer rule did not reach the session"; return 1; }
    skill=$(printf '%s\n' "$reply" | sed -n 's/^SKILL: *`*\([^`]*\)`* *$/\1/p' | head -n1)
    case "$skill" in */skills/poteto-mode/SKILL.md) ;; *) echo "pstack:poteto-mode did not resolve: '$skill'"; return 1 ;; esac
    [ -f "$(dirname "$skill")/references/devin-tools.md" ] || { echo "no devin-tools.md next to $skill"; return 1; }
  }

  check e2e-installed e_installed
  check e2e-session e_session
fi

[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
