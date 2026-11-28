#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-home-rules.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
export FM_HOME=$tmp FM_TEMP_RULES_TODAY=2026-11-28
mkdir -p "$tmp/config/brief-addendum.d" "$tmp/state" "$tmp/data"
printf 'Upstream include.\n' > "$tmp/config/brief-include.md"
printf 'Standing addendum.\n<!-- forbid: alpha | beta | safety -->\n' > "$tmp/config/brief-addendum.md"
printf 'Repo addendum.\n<!-- forbid: gamma | project only -->\n' > "$tmp/config/brief-addendum.d/widget.md"
printf '%s\n' '- [expires: 2026-11-28] [repo: widget] Current instructions.' '<!-- forbid: delta | temporary -->' '- [expires: 2026-11-27] [repo: all] Expired instructions.' '<!-- forbid: epsilon | expired -->' > "$tmp/config/brief-addendum.temp.md"
for kind in ship scout check secondmate; do
  case $kind in
    ship) args=(--mode direct-PR) ;;
    secondmate) args=(--secondmate) ;;
    *) args=(--"$kind") ;;
  esac
  "$ROOT/bin/fm-brief.sh" "$kind" widget "${args[@]}"
  brief="$tmp/data/$kind/brief.md"
  if [ "$kind" = secondmate ]; then
    ! grep -Eq 'Upstream include|Standing addendum|Repo addendum|Current instructions' "$brief" || exit 1
  else
    for text in 'Upstream include' 'Standing addendum' 'Repo addendum' 'Current instructions'; do
      grep -Fq "$text" "$brief" || { echo "missing $kind addition: $text"; exit 1; }
    done
    ! grep -q 'Expired instructions' "$brief" || exit 1
  fi
done
brief="$tmp/data/ship/brief.md"
printf '# Task\nBETA gamma delta epsilon\n<!-- rule-exception: safety | documented reason -->\n<!-- rule-exception: project only |    -->\n' > "$brief"
rc=0
out=$("$ROOT/bin/fm-brief-lint.sh" "$brief" --repo widget) || rc=$?
[ "$rc" = 1 ]
[[ "$out" == *'RULE_CONFLICT: project only'* && "$out" == *'RULE_CONFLICT: temporary'* ]]
[[ "$out" != *'RULE_CONFLICT: safety'* && "$out" != *'RULE_CONFLICT: expired'* ]]
"$ROOT/bin/fm-brief-lint.sh" "$brief" --repo other
# No worktree/pane is created: the fake backend must see a refusal first.
fake=$(make_spawn_fakebin "$tmp/fake" codex)
printf 'codex\n' > "$tmp/config/crew-harness"
touch "$tmp/state/.last-watcher-beat"
git init -q -b main "$tmp/widget"
git -C "$tmp/widget" -c user.name=Test -c user.email=test@example.test commit -q --allow-empty -m seed
rc=0
out=$(fm_test_run_spawn "$tmp" "$tmp/no-pane" "$fake" ship "$tmp/widget" --backend tmux --mode direct-PR --yolo off) || rc=$?
[ "$rc" != 0 ] && [[ "$out" == *'RULE_CONFLICT: project only'* ]] || { printf '%s\n' "$out"; exit 1; }
[ ! -e "$tmp/state/ship.meta" ]
echo 'ok - ship/scout/check only; scoped inclusive expiry; exact exception with reason'
