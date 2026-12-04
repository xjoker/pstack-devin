#!/bin/sh
# Merges upstream pstack-claude main, or the release tag given as the only
# argument (sync-upstream.sh v0.9.175), into this fork's main, stamps the
# Devin manifest's version, and runs check.sh. Never pushes.
set -eu
cd "$(git rev-parse --show-toplevel)"
P=plugins/pstack
D=$(command -v devin || echo /Applications/Devin.app/Contents/Resources/app/extensions/windsurf/devin/bin/devin)
die() { echo "sync-upstream.sh: $1" >&2; exit "${2:-1}"; }

[ "$(git branch --show-current)" = main ] || die "check out main first"
! git rev-parse -q --verify MERGE_HEAD >/dev/null || die "a merge is in progress; resolve it, run git commit --no-edit, then rerun"
[ -z "$(git status --porcelain)" ] || die "commit or stash local changes first"

audited=$(sed -n 's/^Audited Devin CLI: \([^ ]*\).*/\1/p' DEVIN.md)
installed=$(env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin "$D" --version | awk '{print $2}')
[ "$audited" = "$installed" ] ||
  die "Devin $installed is installed, but DEVIN.md is audited against ${audited:-nothing}. Run the devin-compat-audit skill first." 3

git remote get-url upstream >/dev/null 2>&1 || git remote add upstream https://github.com/michael-denyer/pstack-claude.git
# upstream/main is always fetched: check.sh's containment gate measures the
# Devin layer from its merge base.
git fetch -q --no-tags upstream main
if [ -n "${1:-}" ]; then
  git fetch -q --no-tags upstream "refs/tags/$1" || die "upstream has no tag $1"
  new=$(git rev-parse 'FETCH_HEAD^{commit}')
else
  new=$(git rev-parse upstream/main)
fi
version() { git show "$1:$P/.claude-plugin/plugin.json" | node -p 'JSON.parse(require("fs").readFileSync(0, "utf8")).version'; }

# The review range starts where the previous upstream merge left off, also
# when this run follows a conflict merge committed by hand.
prev=$(git merge-base HEAD "$new")
last=$(git rev-list --first-parent --merges -n1 HEAD)
if [ "$prev" = "$new" ] && [ -n "$last" ] && [ "$(git rev-parse "$last^2")" = "$new" ]; then
  prev=$(git merge-base "$last^1" "$new")
fi

if git merge-base --is-ancestor "$new" HEAD; then
  echo "main already contains upstream $(git rev-parse --short "$new")."
elif ! git merge -q --no-ff --no-commit "$new"; then
  node tools/devin/forks.mjs review "$prev" "$new" HEAD
  cat <<'EOF'
Settle each CONFLICT above with one of its commands. For hooks/hooks.json also
port any hook contract change from upstream's hooks/session-start.sh into
hooks/devin-session-start.sh. Then run git commit --no-edit and rerun.
EOF
  exit 1
fi

node -e '
const fs = require("fs"), [d, c] = process.argv.slice(1);
const m = JSON.parse(fs.readFileSync(d, "utf8")), v = JSON.parse(fs.readFileSync(c, "utf8")).version;
if (m.version !== v) { m.version = v; fs.writeFileSync(d, JSON.stringify(m, null, 2) + "\n"); }
' "$P/.devin-plugin/plugin.json" "$P/.claude-plugin/plugin.json"
git add "$P/.devin-plugin/plugin.json"
ver=$(version "$new")
if git rev-parse -q --verify MERGE_HEAD >/dev/null; then
  git commit -q -m "Merge upstream pstack-claude v$ver ($(git rev-parse --short "$new"))"
elif ! git diff --cached --quiet; then
  git commit -q -m "Devin: stamp plugin version $ver"
fi

# Each fork upstream touched in this range, with its why and the commands for
# keeping it, taking upstream's, or merging both. "Yours" is main as it stood
# before the merge of $new.
mine=HEAD
last=$(git rev-list --first-parent --merges -n1 HEAD)
[ -n "$last" ] && [ "$(git rev-parse "$last^2")" = "$new" ] && mine="$last^1"
echo
node tools/devin/forks.mjs review "$prev" "$new" "$mine"
echo

sh tools/devin/check.sh || die "check.sh failed; fix the fork or tools/devin/forks.json in a new commit, then rerun"

echo
echo "upstream v$(version "$prev") -> v$ver, $(git rev-list --count "$prev..$new") commits"
git --no-pager diff --stat "$prev" "$new" -- "$P/hooks" "$P/hooks.json" "$P/agents" "$P/AGENTS.md" "$P/rules" \
  "$P/skills/poteto-mode/SKILL.md" "$P/skills/poteto-mode/references"
echo "Review the paths above (sync-upstream skill, step 3). Nothing was pushed; after the push, run tools/devin/install-local.sh."
