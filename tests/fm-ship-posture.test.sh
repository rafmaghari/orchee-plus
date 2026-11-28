#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-ship-posture.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
export FM_HOME=$tmp
mkdir -p "$tmp/data" "$tmp/config" "$tmp/state"
printf '%s\n' '- local [local-only +yolo] - fixture' '- ship [direct-PR +skiptest +mainline=release/v3] - fixture' '- explicit [no-mistakes] - fixture' > "$tmp/data/projects.md"
mode="$ROOT/bin/fm-project-mode.sh"
[ "$("$mode" unknown)" = 'direct-PR off' ] || { echo 'unregistered project did not default to direct-PR off'; exit 1; }
[ "$("$mode" local)" = 'local-only on' ]
[ "$("$mode" explicit)" = 'no-mistakes off' ]
[ "$("$mode" --mainline ship)" = release/v3 ]
[ "$("$mode" --skiptest ship)" = on ]
"$ROOT/bin/fm-brief.sh" skip ship --mode direct-PR
grep -Fq 'Base branch: release/v3' "$tmp/data/skip/brief.md"
grep -Fq 'gh-axi pr create --draft' "$tmp/data/skip/brief.md"
echo 'ok - registry defaults and opt-ins; selected base and GitHub draft'
