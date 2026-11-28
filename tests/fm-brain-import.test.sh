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

fm_test_run test_import test_refusals
