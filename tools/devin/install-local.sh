#!/bin/sh
# Installs pstack from this fork into the local Claude Code, Codex, OpenCode 2,
# Antigravity, and Devin, or updates it there, and switches any install that
# still comes from upstream over to the fork. Claude Code, Codex, and OpenCode
# install from GitHub, so push main first. -n prints the steps without running.
# Pass harness ids (claude codex opencode agy devin) to limit the run.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 1
dry=
[ "${1:-}" != -n ] || { dry=1; shift; }
only=" ${*:-claude codex opencode agy devin} "
UPSTREAM=michael-denyer/pstack-claude
REPO=$(git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')
MARKET=pstack-claude # the marketplace name in .claude-plugin/marketplace.json, shared with upstream
fails=0

run() { echo "  + $*"; [ -n "$dry" ] || "$@"; }
want() { case "$only" in *" $1 "*) command -v "$2" >/dev/null || { echo "== $1: $2 not found, skipped"; return 1; } ;; *) return 1 ;; esac; }
step() { echo "== $1"; if ! "$2"; then echo "FAIL $1"; fails=$((fails + 1)); fi; }

i_claude() {
  src=$(claude plugin marketplace list --json 2>/dev/null |
    node -e 'const m = JSON.parse(require("fs").readFileSync(0, "utf8")).find(m => m.name === process.argv[1]); console.log(m ? m.repo || m.url || m.path || "" : "")' "$MARKET")
  if [ "$src" != "$REPO" ]; then
    [ -z "$src" ] || run claude plugin marketplace remove "$MARKET" || return 1
    run claude plugin marketplace add "$REPO" || return 1
    run claude plugin install "pstack@$MARKET" || return 1
  else
    run claude plugin marketplace update "$MARKET" || return 1
    run claude plugin update "pstack@$MARKET" || return 1
    # The plugin cache is keyed by version, so a fork commit that keeps
    # upstream's version needs a reinstall to land.
    [ -n "$dry" ] || {
      head=$(git -C "${CLAUDE_CODE_PLUGIN_CACHE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins}/marketplaces/$MARKET" rev-parse HEAD 2>/dev/null)
      have=$(node -e 'const j = require(process.argv[1]); const e = (j.plugins || j)[process.argv[2]] || []; console.log((e.find(x => x.scope === "user") || e[0] || {}).gitCommitSha || "")' \
        "${CLAUDE_CODE_PLUGIN_CACHE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins}/installed_plugins.json" "pstack@$MARKET" 2>/dev/null)
      [ "$head" = "$have" ] || { run claude plugin uninstall "pstack@$MARKET" && run claude plugin install "pstack@$MARKET"; } || return 1
    }
  fi
  [ -n "$dry" ] || claude plugin list 2>&1 | grep -A1 "pstack@$MARKET" | sed -n 's/^ *Version: */  version /p'
}

i_codex() {
  root=$(codex plugin marketplace list 2>/dev/null | awk -v m="$MARKET" '$1 == m { print $2 }')
  src=$([ -n "$root" ] && git -C "$root" remote get-url origin 2>/dev/null | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')
  if [ "$src" != "$REPO" ]; then
    [ -z "$root" ] || run codex plugin marketplace remove "$MARKET" || return 1
    run codex plugin marketplace add "$REPO" || return 1
    run codex plugin add "pstack@$MARKET" || return 1
  else
    run codex plugin marketplace upgrade "$MARKET" || return 1
    # Codex runs a version-keyed copy of the plugin; refresh it when the
    # marketplace moved without a version bump.
    [ -n "$dry" ] || {
      v=$(node -p 'require(process.argv[1]).version' "$root/plugins/pstack/.codex-plugin/plugin.json")
      cache="${CODEX_HOME:-$HOME/.codex}/plugins/cache/$MARKET/pstack/$v"
      diff -rq "$root/plugins/pstack" "$cache" >/dev/null 2>&1 ||
        { run codex plugin remove "pstack@$MARKET" && run codex plugin add "pstack@$MARKET"; } || return 1
    }
  fi
  [ -n "$dry" ] || codex plugin list 2>&1 | grep "pstack@$MARKET" | sed 's/^/  /'
}

# OpenCode 2.2.5's plugin list/update/remove do not see entries that its
# server loads, so the switch edits the one spec string in opencode.json and
# the update falls back to dropping the git package cache, which the server
# refills from #main on reload.
i_opencode() {
  spec="github:$REPO#main"
  conf="${XDG_CONFIG_HOME:-$HOME/.config}/opencode/opencode.json"
  if [ -f "$conf" ] && grep -qF "\"github:$UPSTREAM#main\"" "$conf"; then
    echo "  + replace github:$UPSTREAM#main with $spec in $conf"
    [ -n "$dry" ] || node -e '
const fs = require("fs"), [f, from, to] = process.argv.slice(1);
fs.writeFileSync(f, fs.readFileSync(f, "utf8").replace(JSON.stringify(from), JSON.stringify(to)));
' "$conf" "github:$UPSTREAM#main" "$spec" || return 1
  elif ! { [ -f "$conf" ] && grep -qF "\"$spec\"" "$conf"; }; then
    run opencode plugin add "$spec" || return 1
  fi
  if [ -z "$dry" ] && opencode plugin update "$spec" >/dev/null 2>&1; then :; else
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/opencode/npm"
    name=$(basename "$REPO")
    for d in "$cache/git-$name-"*; do
      [ -e "$d" ] || continue
      echo "  + move $d aside to refetch $spec"
      [ -n "$dry" ] || mv "$d" "$(mktemp -d "${TMPDIR:-/tmp}/opencode-pstack-cache.XXXXXX")/" || return 1
    done
    run opencode reload || return 1
  fi
  [ -n "$dry" ] && return 0
  # The server installs the package in the background after a reload.
  n=0
  while [ "$n" -lt 40 ]; do
    pkg=$(ls -d "${XDG_CACHE_HOME:-$HOME/.cache}/opencode/npm/git-$(basename "$REPO")-"*/*/node_modules/pstack 2>/dev/null | tail -n1)
    count=$(opencode api get /api/skill 2>/dev/null | grep -o '"pstack-[a-z-]*"' | sort -u | wc -l | tr -d ' ')
    [ -n "$pkg" ] && [ "${count:-0}" -gt 0 ] && break
    n=$((n + 1))
    sleep 3
  done
  [ -n "$pkg" ] || { echo "  OpenCode did not fetch $spec; restart it and rerun"; return 1; }
  echo "  version $(node -p 'require(process.argv[1] + "/package.json").version' "$pkg"), $count pstack skills loaded"
}

# Upstream's installer recipe stages a copy without agents/ and installs it.
# The fork then applies its Antigravity layer to that staged copy and installs
# it again (DEVIN.md, Antigravity layer).
i_agy() {
  staged="${XDG_DATA_HOME:-$HOME/.local/share}/open-pstack/pstack-agy"
  if [ -n "$dry" ]; then
    node installer/bin/open-pstack.mjs --only agy --dry-run </dev/null | sed -n '/^agy/,$p' | sed 's/^/  /'
  else
    node installer/bin/open-pstack.mjs --only agy --yes </dev/null >/dev/null || return 1
  fi
  run node tools/devin/agy-overlay.mjs "$staged" || return 1
  run agy plugin install "$staged" || return 1
  [ -n "$dry" ] || agy plugin list 2>&1 | grep -A2 '^- pstack' | sed 's/^/  /'
}

i_devin() {
  dv() { env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin USER="${USER:-}" TERM=xterm "$D" "$@"; }
  src=$(dv plugins info pstack 2>/dev/null | sed -n 's/^ *source: *//p' | head -n1)
  if [ "$src" = "$PWD/plugins/pstack" ]; then
    echo "  linked to this checkout; main is already live"
  elif [ -z "$src" ]; then
    run dv plugins install --local -y "$PWD/plugins/pstack" || return 1
  else
    run dv plugins update pstack || return 1
  fi
}

D=$(command -v devin || echo /Applications/Devin.app/Contents/Resources/app/extensions/windsurf/devin/bin/devin)
want claude claude && step claude i_claude
want codex codex && step codex i_codex
want opencode opencode && step opencode i_opencode
want agy agy && step agy i_agy
case "$only" in *" devin "*) if [ -x "$D" ]; then step devin i_devin; else echo "== devin: not found, skipped"; fi ;; esac

[ "$fails" -eq 0 ] || { echo "$fails harness(es) failed"; exit 1; }
