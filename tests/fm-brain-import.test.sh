#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-brain-import)
FM_TEST_CLEANUP_DIRS+=("$TMP_ROOT")
trap fm_test_cleanup EXIT
SOURCE="$TMP_ROOT/old home"
TARGET="$TMP_ROOT/staged home"
IMPORT="$ROOT/bin/fm-brain-import.py"
mkdir -p "$SOURCE/data/learnings" "$SOURCE/data/reports" "$SOURCE/data/evidence" \
  "$SOURCE/data/example/evidence" "$SOURCE/config" "$SOURCE/state" "$SOURCE/projects" "$TARGET"
files=(data/captain.md data/captain-shared.md data/projects.md data/backlog.md data/done-archive.md
  data/learnings.md data/learnings/HOT.md data/learnings/INDEX-compact.md data/decisions.md
  data/reports/report.md data/evidence/result.txt data/example/report.md data/example/evidence/result.txt
  config/backend config/crew-harness config/startup-memory-budget)
excluded=(state/.lock state/task.meta data/example/status.log .env config/watch.env config/cmux-socket-password
  data/decision-orca.json projects/sentinel data/evidence/.env)
for path in "${files[@]}" "${excluded[@]}"; do
  printf 'fixture %s\n' "$path" > "$SOURCE/$path"
done

test_import() {
  local out path
  out=$(python3 "$IMPORT" "$SOURCE" "$TARGET") || fail "default dry-run failed"
  assert_contains "$out" 'would copy data/backlog.md' 'preview must name durable input'
  [ -z "$(find "$TARGET" -mindepth 1 -print)" ] || fail 'default dry-run wrote to destination'
  python3 "$IMPORT" "$SOURCE" "$TARGET" --dry-run >/dev/null || fail 'explicit dry-run failed'
  python3 "$IMPORT" "$SOURCE" "$TARGET" --apply >/dev/null || fail 'apply failed'
  for path in "${files[@]}"; do
    cmp -s "$SOURCE/$path" "$TARGET/$path" || fail "wrong or absent copy: $path"
  done
  for path in "${excluded[@]}" state projects; do
    [ ! -e "$TARGET/$path" ] || fail "copied excluded path: $path"
  done
  out=$(python3 "$IMPORT" "$SOURCE" "$TARGET" --apply) || fail 'unchanged rerun failed'
  assert_contains "$out" '0 files to copy' 'unchanged rerun should be idempotent'
  out=$(python3 "$IMPORT" "$SOURCE" "$SOURCE" --apply 2>&1) && fail 'same-home apply succeeded'
  assert_contains "$out" 'disjoint' 'same-home refusal should be explicit'
  pass "dry-run is read-only; apply copies only durable files and identical reruns do no work"
}

test_refusals() {
  local target="$TMP_ROOT/locked" out path
  mkdir -p "$target/state"
  printf '%s\n' "$$" > "$target/state/.lock"
  for flag in --dry-run --apply; do
    out=$(python3 "$IMPORT" "$SOURCE" "$target" "$flag" 2>&1) && fail "live lock allowed $flag"
    assert_contains "$out" 'state/.lock' 'lock refusal should identify the marker'
  done
  [ ! -e "$target/data" ] || fail 'live lock did not prevent writes'
  [ "$( < "$target/state/.lock")" = "$$" ] || fail 'import modified the lock'

  target="$TMP_ROOT/conflict"
  mkdir -p "$target/data"
  printf '%s\n' untouched > "$target/data/captain.md"
  out=$(python3 "$IMPORT" "$SOURCE" "$target" --apply 2>&1) && fail 'conflicting file was accepted'
  assert_contains "$out" 'conflict' 'conflict refusal should explain the problem'
  [ "$( < "$target/data/captain.md")" = untouched ] || fail 'existing file was overwritten'
  [ ! -e "$target/data/backlog.md" ] || fail 'copied anything before conflict preflight'

  target="$TMP_ROOT/link-test"
  mkdir "$target"
  ln -s "$SOURCE/state/.lock" "$SOURCE/data/evidence/linked"
  out=$(python3 "$IMPORT" "$SOURCE" "$target" --dry-run 2>&1) && fail 'source symlink was accepted'
  assert_contains "$out" 'data/evidence/linked' 'source symlink refusal should identify the path'
  mv "$SOURCE/data/evidence/linked" "$TMP_ROOT/link.saved"
  target="$TMP_ROOT/redirect"
  mkdir "$target"
  ln -s "$SOURCE/data" "$target/data"
  out=$(python3 "$IMPORT" "$SOURCE" "$target" --apply 2>&1) && fail 'destination symlink was accepted'
  assert_contains "$out" 'data' 'destination symlink refusal should identify the path'
  for path in "${files[@]}" "${excluded[@]}"; do
    [ "$( < "$SOURCE/$path")" = "fixture $path" ] || fail "source modified: $path"
  done
  pass "live lock, conflicts, and links stop import without modifying source or destination files"
}

test_text_only() {
  local source="$TMP_ROOT/text source" target="$TMP_ROOT/text target" out mode
  mkdir -p "$source/data/widget/evidence" "$source/data/evidence" "$target" "$TMP_ROOT/full"
  printf 'clip' > "$source/data/widget/evidence/clip.mp4"
  printf '\000binary' > "$source/data/evidence/binary.txt"
  dd if=/dev/zero bs=1048576 count=1 2>/dev/null | tr '\000' a > "$source/data/evidence/limit.log"
  cp "$source/data/evidence/limit.log" "$source/data/evidence/large.log"
  printf 'a' >> "$source/data/evidence/large.log"
  out=$(python3 "$IMPORT" "$source" "$target") || fail 'default preview failed'
  assert_contains "$out" 'skipped 3 files (1048588 bytes)' 'default preview reports skipped bytes'
  [[ "$out" != *'would copy data/widget/evidence/clip.mp4'* ]] || fail 'preview would copy media'
  [ -z "$(find "$target" -mindepth 1 -print)" ] || fail 'preview wrote to target'
  python3 "$IMPORT" "$source" "$target" --apply --text-only >/dev/null || fail 'text-only apply failed'
  [ -f "$target/data/evidence/limit.log" ] || fail 'text at exactly 1 MiB was rejected'
  for mode in data/widget/evidence/clip.mp4 data/evidence/large.log data/evidence/binary.txt; do
    [ ! -e "$target/$mode" ] || fail "copied skipped file: $mode"
  done
  python3 "$IMPORT" "$source" "$TMP_ROOT/full" --apply --with-artifacts >/dev/null || fail 'artifact opt-in failed'
  cmp "$source/data/widget/evidence/clip.mp4" "$TMP_ROOT/full/data/widget/evidence/clip.mp4" || fail 'artifact opt-in did not copy media'
  pass 'default text-only, byte cap, binary filtering, and artifact opt-in'
}

test_artifact_index() {
  local source="$TMP_ROOT/index source" target="$TMP_ROOT/index target" out
  mkdir -p "$source/data/widget/evidence" "$target/data/widget"
  printf 'clip' > "$source/data/widget/evidence/clip.mp4"
  printf '# Existing notes\n' > "$target/data/widget/ARTIFACTS.md"
  python3 "$IMPORT" "$source" "$target" --apply >/dev/null || fail 'index apply failed'
  python3 - "$source" "$target" <<'PY' || fail 'references must index absolute paths and metadata without copying'
import csv
from pathlib import Path
import sys
source, target = (Path(p).resolve() for p in sys.argv[1:])
relative = 'data/widget/evidence/clip.mp4'
clip = source / relative
with (target / 'data/artifacts-index.tsv').open(newline='') as stream:
    rows = list(csv.DictReader(stream, delimiter='\t'))
assert rows == [{'relative_path': relative, 'absolute_source_path': str(clip),
                 'bytes': str(clip.stat().st_size), 'mtime_ns': str(clip.stat().st_mtime_ns)}]
assert str(clip) in (target / 'data/ARTIFACTS.md').read_text()
note = (target / 'data/widget/ARTIFACTS.md').read_text()
assert note.startswith('# Existing notes\n')
assert 'Artifacts (kept in old home)' in note and str(clip) in note
assert not (target / relative).exists()
PY
  out=$(python3 "$IMPORT" "$source" "$target" --apply) || fail 'index rerun failed'
  assert_contains "$out" '0 files to copy' 'rerun should not recopy'
  [ "$(grep -Fc 'Artifacts (kept in old home)' "$target/data/widget/ARTIFACTS.md")" = 1 ] || fail 'rerun duplicated the index'
  pass 'artifact indexes reference old-home files without copying them and can be rerun'
}

if [ "$#" -gt 0 ]; then
  fm_test_run "$@"
else
  fm_test_run test_import test_refusals test_text_only test_artifact_index
fi
