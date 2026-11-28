#!/usr/bin/env bash
# Install a clone-local pre-push firewall; never contact a remote.
# Usage: fm-push-firewall.sh <project-clone-root> [<registry-name>]
set -euo pipefail
repo=$(cd -- "${1:?project clone root required}" && pwd -P)
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
name=${2:-${repo##*/}}
if ! [ "$(git -C "$repo" rev-parse --show-toplevel)" -ef "$repo" ]; then
  echo 'error: firewall requires a clone root' >&2; exit 1
fi
mode=$("$here/fm-project-mode.sh" "$name")
if [ "${mode%% *}" = local-only ] || ! git -C "$repo" remote get-url origin >/dev/null 2>&1; then exit 0; fi
# A linked checkout must not administer its siblings' hook configuration.
git_dir=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)
if ! [ -d "$repo/.git" ] || ! [ "$git_dir" -ef "$repo/.git" ] || [ -L "$repo/.git" ]; then
  echo 'error: firewall requires the primary clone with its own .git directory' >&2; exit 1
fi
branch=$("$here/fm-project-mode.sh" --mainline "$name")
if [ -z "$branch" ]; then
  branch=$(git -C "$repo" symbolic-ref -q refs/remotes/origin/HEAD || true)
  branch=${branch#refs/remotes/origin/}
  if [ -z "$branch" ]; then
    # Keep the same conventional fallback order as fleet sync: main, master.
    branch=main
    if git -C "$repo" show-ref --verify --quiet refs/heads/master && ! git -C "$repo" show-ref --verify --quiet refs/heads/main; then
      branch=master
    fi
  fi
fi
git check-ref-format "refs/heads/$branch"
managed="$git_dir/fm-firewall-hooks"
[ ! -L "$managed" ] || { echo 'error: firewall hook directory is a symlink' >&2; exit 1; }
original=$(git -C "$repo" rev-parse --path-format=absolute --git-path hooks)
mkdir -p -- "$managed"
lock="$managed/install.lock"
mkdir -- "$lock" || { echo "error: concurrent firewall installation at $managed" >&2; exit 1; }
trap 'rmdir -- "$lock"' EXIT
if [ "$original" != "$managed" ]; then
  printf '%s\n' "$original" > "$managed/original"
else
  IFS= read -r original < "$managed/original"
  [ "$original" != "$managed" ] || exit 1
fi
# The hook is self-contained and runs in any linked checkout of this clone.
# The other standard client hooks still use their original paths and arguments.
{
  printf '#!/usr/bin/env bash\nprotected=%q\noriginal=%q\n' "refs/heads/$branch" "$original"
  cat <<'HOOK'
set -euo pipefail
name=${0##*/}
if [ "$name" != pre-push ]; then
  if [ -x "$original/$name" ]; then exec "$original/$name" "$@"; fi
  exit 0
fi
refs=$(cat)
if [ -x "$original/pre-push" ]; then
  "$original/pre-push" "$@" < <(printf '%s' "$refs"; [ -z "$refs" ] || printf '\n')
fi
while read -r _ _ destination _; do
  if [ "$destination" = "$protected" ]; then
    printf 'mainline firewall: refusing push to protected mainline %s; use a pull request\n' "$protected" >&2
    exit 1
  fi
done <<< "$refs"
HOOK
} > "$lock/pre-push"
chmod 755 "$lock/pre-push"
if cmp -s "$lock/pre-push" "$managed/pre-push" && [ -x "$managed/pre-push" ]; then
  rm -f -- "$lock/pre-push"
else
  mv -f -- "$lock/pre-push" "$managed/pre-push"
fi
for hook in applypatch-msg pre-applypatch post-applypatch pre-commit pre-merge-commit prepare-commit-msg commit-msg post-commit pre-rebase post-checkout post-merge post-rewrite pre-auto-gc sendemail-validate reference-transaction post-index-change; do
  # Keep the hot-path cost unchanged when the incumbent had no such hook.
  if [ -x "$original/$hook" ] && [ ! -e "$managed/$hook" ]; then ln -s pre-push "$managed/$hook"; fi
done
if [ "$(git -C "$repo" config --local --get core.hooksPath || true)" != "$managed" ]; then
  git -C "$repo" config --local core.hooksPath "$managed"
fi
