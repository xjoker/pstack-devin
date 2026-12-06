#!/bin/sh
# The weekly refresh in one command: merges the latest upstream release (or
# the tag given, update.sh v0.9.177) with sync-upstream.sh, runs the full
# check, pushes main after a yes, updates every local install, and runs the
# end-to-end check. It stops where a person decides: a merge conflict, a
# failing check, the Devin audit, or the push. -y pushes without asking.
# Rerun it after settling a stop; every step picks up from the current state.
set -eu
cd "$(git rev-parse --show-toplevel)"
UPSTREAM=michael-denyer/pstack-claude
die() { echo "update.sh: $1" >&2; exit "${2:-1}"; }
yes=
[ "${1:-}" != -y ] || { yes=1; shift; }

if [ -n "${1:-}" ]; then
  tag=$1
elif command -v gh >/dev/null && tag=$(gh release list -R "$UPSTREAM" -L 1 --exclude-pre-releases --json tagName -q '.[0].tagName' 2>/dev/null) && [ -n "$tag" ]; then
  :
else
  tag=$(git ls-remote --refs --tags "https://github.com/$UPSTREAM.git" 'v*' | sed 's#.*refs/tags/##' | sort -V | tail -n1)
fi
[ -n "$tag" ] || die "cannot find upstream's latest release; pass the tag"
echo "== sync upstream $tag"
sh tools/devin/sync-upstream.sh "$tag" || exit $?

git fetch -q origin main
ahead=$(git rev-list --count origin/main..HEAD)
behind=$(git rev-list --count HEAD..origin/main)
[ "$behind" -eq 0 ] || die "origin/main has $behind commit(s) main lacks; merge them first"

if [ "$ahead" -gt 0 ]; then
  echo
  echo "== full check"
  sh tools/devin/check.sh --full || die "check.sh --full failed; fix it in a new commit and rerun"
  echo
  git --no-pager log --oneline origin/main..HEAD
  if [ -z "$yes" ]; then
    [ -t 0 ] || die "push $ahead commit(s) to origin/main: rerun with -y, or push by hand and rerun" 2
    printf 'Push these %s commit(s) to origin/main? [y/N] ' "$ahead"
    read -r answer
    case "$answer" in [yY]*) ;; *) die "not pushed; rerun when ready" 2 ;; esac
  fi
  git push origin main
else
  echo "origin/main is up to date with main; nothing to push."
fi

echo
echo "== local installs"
sh tools/devin/install-local.sh || die "install-local.sh failed for the harness(es) above"
echo
echo "== end-to-end check"
sh tools/devin/check.sh --e2e
