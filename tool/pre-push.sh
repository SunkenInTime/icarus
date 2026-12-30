#!/bin/sh
# Icarus pre-push hook. tool/install_pre_push.mjs copies it into the clone's
# own hooks folder, so checking out a branch never changes what runs.
#
# Commits being pushed can be someone else's: they are only ever read. The
# policy script comes from origin/main, and runs outside the checkout because
# Node launchers read settings from the current folder.
main=refs/remotes/origin/main
skip() {
  echo "pre-push: $1, so the repo policy check did not run." >&2
  exit 0
}

command -v node >/dev/null 2>&1 || skip "node is not on PATH"
git cat-file -e "$main:tool/repo_policy.mjs" 2>/dev/null || skip "origin/main has not been fetched"
work=$(mktemp -d) || skip "no temporary folder could be made"
trap 'rm -rf "$work"' EXIT
mkdir "$work/main"
git archive "$main" tool | tar -x -C "$work/main" || skip "origin/main could not be read"

while read -r _ commit _ _; do
  # A deleted branch, or a commit from before the check.
  git cat-file -e "$commit:tool/repo_policy.mjs" 2>/dev/null || continue
  rm -rf "$work/pushed" && mkdir "$work/pushed"
  GIT_LFS_SKIP_SMUDGE=1 git archive "$commit" | tar -x -C "$work/pushed" || skip "the pushed commit could not be read"
  # A link could lead the check to files outside the commit.
  find "$work/pushed" -type l -exec rm -f {} +
  base=$(git merge-base "$commit" "$main" 2>/dev/null) || base=$commit
  git diff --name-only "$base" "$commit" >"$work/changed"
  if ! (cd "$work" && node main/tool/repo_policy.mjs check "$work/pushed" "$work/changed") </dev/null >&2; then
    echo "pre-push: not pushed. The commit breaks the repo policy on origin/main, as listed above." >&2
    echo "An old branch can fail on newer rules: merge main, or push it as it is with --no-verify." >&2
    exit 1
  fi
done
