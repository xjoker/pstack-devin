#!/bin/sh
# Devin SessionStart hook. Devin adds only JSON additionalContext to the
# session, so this prints session-start-context.md unchanged inside that JSON,
# or {} when the sheet or the environment turns routing off.
# Claude Code and MiniMax Code run this entry of hooks/hooks.json too; only
# Devin sets DEVIN_PLUGIN_ROOT, so elsewhere it prints nothing.
set -eu
root="${DEVIN_PLUGIN_ROOT:-}"
[ -n "$root" ] || exit 0
sheet="${XDG_CONFIG_HOME:-$HOME/.config}/devin/pstack-models.md"

# A sheet that cannot be decoded counts as missing, so injection stays on.
if [ -f "$sheet" ] && [ -r "$sheet" ] && normalized=$(sh "$root/skills/setup-pstack/scripts/read-sheet.sh" "$sheet"); then
  :
else
  normalized=
fi
if [ "${PSTACK_SESSION_HOOK:-}" = off ] || printf '%s\n' "$normalized" | grep -qx 'session hook: off'; then
  printf '{}\n'
  exit 0
fi

LC_ALL=C awk -f "$root/hooks/json.awk" -f "$root/hooks/devin-context.awk" "$root/hooks/session-start-context.md"
