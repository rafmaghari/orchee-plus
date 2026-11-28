#!/usr/bin/env bash
# Usage: fm-brief-lint.sh <brief-path> --repo <registry-name>
# Exit 0 clean, 1 RULE_CONFLICT, 2 unreadable or malformed input/policy.
set -euo pipefail
if [ "$#" != 3 ] || [ "$2" != --repo ] || [ ! -f "$1" ]; then
  echo "usage: fm-brief-lint.sh <brief-path> --repo <registry-name>" >&2
  exit 2
fi
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
home=${FM_HOME:-${FM_ROOT_OVERRIDE:-${here%/bin}}}
config=${FM_CONFIG_OVERRIDE:-$home/config}
# shellcheck source=bin/fm-brief-policy-lib.sh
. "$here/fm-brief-policy-lib.sh"
rules=$(fm_brief_addenda "$config" "$3") || { echo "error: cannot read brief addenda under $config" >&2; exit 2; }
[[ "$rules" == *'<!-- forbid:'* ]] || exit 0

# Only worker-entered task content, never the generated instructions or addenda.
task=$(awk '
  on && /^# (Herdr lifecycle|Setup|Run context|Rules|Definition of done|Default verdict|Evidence|Project memory|Home brief additions|Home brief addenda)([[:blank:]]|$)/ { exit }
  on { print }
  /^# (Task|Assignment|Claim under test)[[:blank:]]*$/ { on = 1 }
' "$1") || exit 2
exceptions=$(printf '%s\n' "$task" | awk '
  /^[[:blank:]]*<!-- rule-exception: .+ \| .*-->[[:blank:]]*$/ {
    sub(/^[[:blank:]]*<!-- rule-exception: /, "")
    sub(/[[:blank:]]*-->[[:blank:]]*$/, "")
    split_at = index($0, " | ")
    reason = substr($0, split_at + 3)
    if (split_at > 1 && reason ~ /[^[:blank:]]/) print substr($0, 1, split_at - 1)
  }
')
task=$(printf '%s\n' "$task" | awk '!/^[[:blank:]]*<!-- rule-exception: .*-->[[:blank:]]*$/')
result=0
while IFS= read -r rule; do
  case "$rule" in
    *'<!-- forbid:'*) ;;
    *) continue ;;
  esac
  # Only a standalone policy comment is directive; prose examples are not.
  trimmed=${rule#"${rule%%[![:blank:]]*}"}
  case "$trimmed" in
    '<!-- forbid: '*' -->') ;;
    '<!-- forbid:'*) echo "error: malformed forbid rule" >&2; exit 2 ;;
    *) continue ;;
  esac
  body=${trimmed#'<!-- forbid: '}
  body=${body%' -->'}
  pattern=${body%' | '*}
  name=${body##*' | '}
  if [ "$pattern" = "$body" ] || [[ "$pattern" != *[![:blank:]]* || "$name" != *[![:blank:]]* ]]; then
    echo "error: forbid rule needs an ERE and rule name" >&2
    exit 2
  fi
  rc=0
  matches=$(printf '%s\n' "$task" | LC_ALL=C grep -Eio -e "$pattern") || rc=$?
  if [ "$rc" -gt 1 ]; then
    echo "error: invalid forbid regex for rule '$name'" >&2
    exit 2
  fi
  if [ "$rc" = 0 ] && ! grep -Fxq -- "$name" <<< "$exceptions"; then
    while IFS= read -r match; do printf 'RULE_CONFLICT: %s :: %s\n' "$name" "$match"; done <<< "$matches"
    result=1
  fi
done <<< "$rules"
exit "$result"
