#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-mainline-firewall.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
export FM_HOME=$tmp
mkdir -p "$tmp/data" "$tmp/projects" "$tmp/state" "$tmp/config"
printf '%s\n' '- widget [direct-PR +mainline=release/v3] - fixture' > "$tmp/data/projects.md"
git init -q --bare -b main "$tmp/remote"
git init -q --bare -b main "$tmp/mirror"
git clone -q "$tmp/remote" "$tmp/projects/widget"
cd "$tmp/projects/widget"
git -c user.name=Test -c user.email=test@example.test commit -q --allow-empty -m seed
git push -q origin HEAD:main HEAD:release/v3
git remote set-head origin main
git checkout -q -b release/v3 --track origin/release/v3
git remote add mirror "$tmp/mirror"
printf '%s\n' .custom-hooks/ .incumbent > .git/info/exclude
mkdir .custom-hooks
git config core.hooksPath .custom-hooks
cat > .custom-hooks/pre-push <<'HOOK'
#!/bin/sh
printf '%s\n' "$@" >> .incumbent
cat >> .incumbent
[ "$1" != reject ]
HOOK
chmod +x .custom-hooks/pre-push
"$ROOT/bin/fm-fleet-sync.sh" widget
test -x .git/fm-firewall-hooks/pre-push
test -x .custom-hooks/pre-push
"$ROOT/bin/fm-push-firewall.sh" "$PWD"
git push -q origin HEAD:topic
grep -Fq 'refs/heads/topic' .incumbent
git -c user.name=Test -c user.email=test@example.test commit -q --allow-empty -m next
for refspec in HEAD:release/v3 :release/v3; do
  if git push origin "$refspec" > "$tmp/push" 2>&1; then
    # Git need not call a hook on an up-to-date ref; the test always uses a new head.
    echo "mainline push escaped: $refspec"; exit 1
  fi
  grep -Fq 'protected mainline' "$tmp/push"
done
if git push mirror HEAD:release/v3 > "$tmp/push" 2>&1; then exit 1; fi
grep -Fq 'protected mainline' "$tmp/push"
git push -q mirror HEAD:mirror-topic
git remote add reject "$tmp/mirror"
if git push reject HEAD:must-not-land > "$tmp/push" 2>&1; then
  echo 'incumbent veto was skipped'; exit 1
fi
! git -C "$tmp/mirror" show-ref --verify --quiet refs/heads/must-not-land || exit 1
echo 'ok - local hook chain, branch updates/deletes refused across remotes, topic pushes allowed'
