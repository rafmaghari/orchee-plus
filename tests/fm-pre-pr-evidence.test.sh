#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-pre-pr-evidence.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
export FM_HOME=$tmp
mkdir -p "$tmp/data" "$tmp/config" "$tmp/state"
printf '%s\n' '- skip [direct-PR +skiptest] - fixture' > "$tmp/data/projects.md"
"$ROOT/bin/fm-brief.sh" gate widget --mode direct-PR
"$ROOT/bin/fm-brief.sh" skip skip --mode direct-PR
"$ROOT/bin/fm-brief.sh" local widget --mode local-only
"$ROOT/bin/fm-brief.sh" nm widget --mode no-mistakes
"$ROOT/bin/fm-brief.sh" manual widget --mode no-mistakes --pr manual
gated="$tmp/data/gate/brief.md"
awk '/^## Pre-PR evidence/{gate=NR} /gh-axi pr create --draft/{draft=NR} END {exit !(gate && draft > gate)}' "$gated" ||
  { echo 'missing approval gate before draft creation'; exit 1; }
grep -Fq 'explicit approval of that exact HEAD and evidence' "$gated"
grep -Fq 'only when recording was explicitly requested' "$gated"
for id in nm manual; do
  grep -Fq '# Definition of done' "$tmp/data/$id/brief.md"
  grep -Fq '## Pre-PR evidence' "$tmp/data/$id/brief.md"
done
for id in skip local; do
  ! grep -Fq '## Pre-PR evidence' "$tmp/data/$id/brief.md" || exit 1
done
grep -Fq 'gh-axi pr create --draft' "$tmp/data/skip/brief.md"
echo 'ok - approval before draft creation or publishing pipeline; skiptest and local-only exempt'
