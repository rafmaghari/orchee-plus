#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-brain-import)
FM_TEST_CLEANUP_DIRS+=("$TMP_ROOT")
cleanup_import_fixtures() {
  local path
  for path in 'permission source/data/widget/evidence/no-traverse' \
    'permission source/data/widget/evidence/clip.mp4' 'blocked source/data/durable.md'; do
    if [ -e "$TMP_ROOT/$path" ]; then
      chmod u+rwx "$TMP_ROOT/$path"
    fi
  done
  fm_test_cleanup
}
trap cleanup_import_fixtures EXIT
SOURCE="$TMP_ROOT/old home"
TARGET="$TMP_ROOT/staged home"
IMPORT="$ROOT/bin/fm-brain-import.py"
mkdir -p "$SOURCE/data/learnings" "$SOURCE/data/reports" "$SOURCE/data/evidence" \
  "$SOURCE/data/example/evidence" "$SOURCE/config" "$SOURCE/state" "$SOURCE/projects" "$TARGET"
files=(data/captain.md data/captain-shared.md data/projects.md data/backlog.md data/done-archive.md
  data/learnings.md data/learnings/HOT.md data/learnings/INDEX-compact.md data/decisions.md
  data/example/report.md data/decision-orca.json config/backend config/crew-harness config/startup-memory-budget)
excluded=(state/.lock state/task.meta data/example/status.log .env config/watch.env config/cmux-socket-password
  data/reports/report.md data/evidence/result.txt data/example/evidence/result.txt projects/sentinel data/evidence/.env)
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
  out=$(python3 "$IMPORT" "$SOURCE" "$target" --dry-run --with-artifacts 2>&1) && fail 'artifact opt-in followed a source symlink'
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

test_notes_only() {
  python3 - "$TMP_ROOT" "$IMPORT" <<'PY' || fail 'notes-only migration must inventory all omitted data and config files'
import csv
import hashlib
import os
from pathlib import Path
import stat
import subprocess
import sys

root, importer = map(Path, sys.argv[1:])
source, target, full = (root.resolve() / name for name in ('real source', 'notes target', 'full target'))
for home in (source, target, full):
    home.mkdir()

notes = {
    'data/backlog.md', 'data/secondmates.json', 'data/preferences.toml',
    'data/learnings/deep/tip.txt', 'data/learnings/deep/extensionless',
    'data/widget/brief.md', 'data/widget/report.md', 'data/widget/context.txt',
    'data/widget/decisions.json', 'config/backend', 'config/preferences.toml',
}
omitted = {
    'data/widget/evidence/clip.mp4': (b'clip', 'media'),
    'data/widget/evidence/screenshot.png': (b'image', 'media'),
    'data/widget/evidence/run.log': (b'log', 'subdir'),
    'data/widget/worktree/package.json': (b'{}', 'subdir'),
    'data/widget/worktree/main.py': (b'pass', 'subdir'),
    'data/widget/worktree/node_modules/x.js': (b'0', 'subdir'),
    'data/widget/worktree/.git/config': (b'config', 'subdir'),
    'data/widget/state.json': (b'\0binary', 'binary'),
    'data/widget/boundary.txt': (b'a' * 1048576, 'too-large'),
    'data/widget/oversized.md': (b'a' * 1048577, 'too-large'),
    'data/evidence/only/result.txt': (b'evidence only', 'subdir'),
    'config/watch.env': (b'not a real credential', 'subdir'),
    'config/brief-addendum.d/widget.md': (b'foreign policy', 'subdir'),
}
for relative, content in [(p, b'note\n') for p in notes] + [(p, v[0]) for p, v in omitted.items()]:
    path = source / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content)
link = 'data/widget/worktree/link'
(source / link).symlink_to(source / 'data/learnings', target_is_directory=True)


def manifest():
    result = {}
    for path in (source, *source.rglob('*')):
        st = path.lstat()
        digest = hashlib.sha256(path.read_bytes()).hexdigest() if stat.S_ISREG(st.st_mode) else None
        result[path.relative_to(source)] = (digest, st.st_mtime_ns, st.st_mode)
    return result


def run(home, *options):
    return subprocess.check_output([sys.executable, str(importer), str(source), str(home), *options],
                                   env=dict(os.environ, TMPDIR=str(source)), text=True)


before = manifest()
preview = run(target, '--dry-run')
assert not list(target.iterdir()), 'dry-run wrote to destination'
applied = run(target, '--apply')
assert manifest() == before, 'import changed source sha256, mode or mtime'
references = {'data/ARTIFACTS.md', 'data/artifacts-index.tsv', 'data/widget/ARTIFACTS.md'}
actual = {p.relative_to(target).as_posix() for p in target.rglob('*') if p.is_file()} - references
assert actual == notes, f'copy scope: missing={sorted(notes - actual)} unexpected={sorted(actual - notes)}'
for relative in notes:
    assert (source / relative).read_bytes() == (target / relative).read_bytes(), relative

with (target / 'data/artifacts-index.tsv').open(newline='') as stream:
    rows = list(csv.DictReader(stream, delimiter='\t'))
reasons = {p: v[1] for p, v in omitted.items()} | {link: 'subdir'}
assert len(rows) == len(reasons), rows
assert {row['relative_path'] for row in rows} == reasons.keys(), rows
for row in rows:
    relative = row['relative_path']
    path = source / relative
    st = path.lstat()
    assert row == {'relative_path': relative, 'absolute_source_path': str(path),
                   'bytes': str(st.st_size), 'mtime_ns': str(st.st_mtime_ns),
                   'reason': reasons[relative]}, row

widget = [row for row in rows if row['relative_path'].startswith('data/widget/')]
widget_bytes = sum(int(row['bytes']) for row in widget)
summary = (target / 'data/ARTIFACTS.md').read_text()
assert str(source / 'data/widget') in summary
assert f'{len(widget)} files, {widget_bytes} bytes, 2 media' in summary
assert all(row['absolute_source_path'] not in summary for row in rows)
pointer = (target / 'data/widget/ARTIFACTS.md').read_text()
assert str(source / 'data/widget') in pointer and 'artifacts-index.tsv' in pointer
assert not (target / 'data/evidence').exists(), 'artifact-only task was imported'
copy_bytes = sum((source / p).stat().st_size for p in notes)
indexed_bytes = sum(int(row['bytes']) for row in rows)
assert f'{len(notes)} files to copy ({copy_bytes} bytes)' in preview
assert f'copied {len(notes)} files ({copy_bytes} bytes)' in applied
for output in (preview, applied):
    assert f'{len(rows)} files ({indexed_bytes} bytes)' in output
assert '0 files to copy' in run(target, '--apply', '--text-only')
assert manifest() == before, 'rerun changed source sha256, mode or mtime'

run(full, '--apply', '--with-artifacts')
relative = 'data/widget/evidence/clip.mp4'
assert (full / relative).read_bytes() == (source / relative).read_bytes()
assert not (full / 'data/artifacts-index.tsv').exists()
assert manifest() == before, 'artifact opt-in changed source sha256, mode or mtime'
PY
  pass 'notes-only exact copy scope, complete artifact metadata and summaries, and unchanged source manifest'
}

test_artifact_index() {
  local source="$TMP_ROOT/index source" target="$TMP_ROOT/index target" out
  mkdir -p "$source/data/widget/evidence" "$target/data/widget"
  printf 'Task report\n' > "$source/data/widget/report.md"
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
                 'bytes': str(clip.stat().st_size), 'mtime_ns': str(clip.stat().st_mtime_ns),
                 'reason': 'media'}]
assert str(clip.parent.parent) in (target / 'data/ARTIFACTS.md').read_text()
note = (target / 'data/widget/ARTIFACTS.md').read_text()
assert note.startswith('# Existing notes\n')
assert 'Artifacts (kept in old home)' in note and str(clip.parent.parent) in note
assert not (target / relative).exists()
PY
  out=$(python3 "$IMPORT" "$source" "$target" --apply) || fail 'index rerun failed'
  assert_contains "$out" '0 files to copy' 'rerun should not recopy'
  [ "$(grep -Fc 'Artifacts (kept in old home)' "$target/data/widget/ARTIFACTS.md")" = 1 ] || fail 'rerun duplicated the index'
  pass 'artifact indexes reference old-home files without copying them and can be rerun'
}

test_inaccessible_artifacts() {
  local source="$TMP_ROOT/permission source" target="$TMP_ROOT/permission target" out
  local evidence="$source/data/widget/evidence"
  mkdir -p "$evidence/no-traverse" "$target"
  printf 'Task report\n' > "$source/data/widget/report.md"
  printf 'result\n' > "$evidence/no-traverse/result.txt"
  printf 'clip\n' > "$evidence/clip.mp4"
  chmod 600 "$evidence/no-traverse"
  chmod 000 "$evidence/clip.mp4"
  [ ! -x "$evidence/no-traverse" ] && [ ! -r "$evidence/clip.mp4" ] || fail 'permission fixture is readable'

  out=$(python3 "$IMPORT" "$source" "$target" --dry-run) || fail 'inaccessible artifacts blocked preview'
  [ -z "$(find "$target" -mindepth 1 -print)" ] || fail 'preview wrote to destination'
  out=$(python3 "$IMPORT" "$source" "$target" --apply 2>&1) || fail "inaccessible artifacts blocked apply: $out"
  assert_contains "$out" 'inaccessible: 2' 'summary must count inaccessible entries separately'
  cmp -s "$source/data/widget/report.md" "$target/data/widget/report.md" || fail 'task report was not copied'
  python3 - "$source" "$target" <<'PY' || fail 'inaccessible entries must be indexed without bytes or mtime'
import csv
from pathlib import Path
import sys
source, target = (Path(p).resolve() for p in sys.argv[1:])
with (target / 'data/artifacts-index.tsv').open(newline='') as stream:
    rows = list(csv.DictReader(stream, delimiter='\t'))
assert rows == [
    {'relative_path': p, 'absolute_source_path': str(source / p),
     'bytes': '', 'mtime_ns': '', 'reason': 'inaccessible'}
    for p in ('data/widget/evidence/clip.mp4', 'data/widget/evidence/no-traverse/result.txt')
], rows
PY
  [ ! -e "$target/data/widget/evidence" ] || fail 'task evidence was copied'
  out=$(python3 "$IMPORT" "$source" "$target" --apply) || fail 'unreadable artifact index was not reusable'
  assert_contains "$out" '0 files to copy' 'rerun must not recopy notes'
  pass 'inaccessible artifact entries are indexed without aborting preview or apply'
}

test_unreadable_note() {
  local source="$TMP_ROOT/blocked source" target="$TMP_ROOT/blocked target" flag out
  mkdir -p "$source/data" "$target"
  printf 'Readable\n' > "$source/data/backlog.md"
  printf 'Unreadable\n' > "$source/data/durable.md"
  chmod 000 "$source/data/durable.md"
  [ ! -r "$source/data/durable.md" ] || fail 'permission fixture is readable'
  for flag in --dry-run --apply; do
    out=$(python3 "$IMPORT" "$source" "$target" "$flag" 2>&1) && fail "$flag accepted an unreadable durable note"
    assert_contains "$out" 'Permission denied' 'refusal must explain the permission error'
    assert_contains "$out" 'data/durable.md' 'refusal must name the note'
    [ -z "$(find "$target" -mindepth 1 -print)" ] || fail "$flag published before preflight passed"
  done
  pass 'unreadable durable notes fail preview and apply without publishing anything'
}

test_inherit_config() {
  local source="$TMP_ROOT/config source" target="$TMP_ROOT/config target" out file
  mkdir -p "$source/config" "$target"
  for file in brief-include.md brief-addendum.md brief-addendum-team.md gh-accounts; do
    printf 'Source %s\n' "$file" > "$source/config/$file"
  done
  printf 'not a real secret\n' > "$source/config/secret.md"
  printf '\0binary' > "$source/config/brief-addendum-binary.md"
  dd if=/dev/zero bs=1048576 count=1 2>/dev/null | tr '\000' x > "$source/config/brief-addendum-large.md"
  out=$(python3 "$IMPORT" "$source" "$target" --apply) || fail 'fresh config apply failed'
  assert_contains "$out" 'brief policy: copied' 'summary must report inherited brief policy'
  for file in brief-include.md brief-addendum.md brief-addendum-team.md gh-accounts; do
    cmp -s "$source/config/$file" "$target/config/$file" || fail "missing or invalid inherited config: $file"
  done
  for file in secret.md brief-addendum-binary.md brief-addendum-large.md; do
    [ ! -e "$target/config/$file" ] || fail "copied ineligible config: $file"
  done
  out=$(python3 "$IMPORT" "$source" "$target" --apply) || fail 'inherited config rerun failed'
  assert_contains "$out" '0 files to copy' 'rerun must not recopy config'
  pass 'fresh destinations get eligible brief policy and account mapping but not secrets'
}

test_keep_config() {
  local source="$TMP_ROOT/local-policy source" target="$TMP_ROOT/local-policy target" out
  mkdir -p "$source/config" "$target/config"
  printf 'Foreign policy\n' > "$source/config/brief-addendum.md"
  printf 'Foreign include\n' > "$source/config/brief-include.md"
  printf 'foreign-map\n' > "$source/config/gh-accounts"
  printf 'Local policy\r\n\n' > "$target/config/brief-addendum.md"
  printf 'local-map\n' > "$target/config/gh-accounts"
  out=$(python3 "$IMPORT" "$source" "$target" --apply) || fail 'apply with local policy failed'
  printf 'Local policy\r\n\n' | cmp -s - "$target/config/brief-addendum.md" || fail 'local addendum changed'
  printf 'local-map\n' | cmp -s - "$target/config/gh-accounts" || fail 'local account map changed'
  [ ! -e "$target/config/brief-include.md" ] || fail 'foreign policy was mixed into local policy'
  assert_contains "$out" 'brief policy: kept destination' 'summary must report preserved policy'
  pass 'existing local brief policy and account mapping remain byte-identical'
}

if [ "$#" -gt 0 ]; then
  fm_test_run "$@"
else
  fm_test_run test_import test_refusals test_notes_only test_artifact_index \
    test_inaccessible_artifacts test_unreadable_note test_inherit_config test_keep_config
fi
