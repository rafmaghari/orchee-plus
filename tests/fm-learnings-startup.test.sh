#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-learnings-startup)
FM_TEST_CLEANUP_DIRS+=("$TMP_ROOT")
trap fm_test_cleanup EXIT
mkdir -p "$TMP_ROOT/code" "$TMP_ROOT/home/config" "$TMP_ROOT/home/state"
DATA="$TMP_ROOT/home/data"
mkdir -p "$DATA/learnings"
printf '%s\n' manual > "$TMP_ROOT/home/config/backlog-backend"
printf '%s\n' 100 > "$TMP_ROOT/home/config/startup-memory-budget"
printf '%s\n' HOT-CONTENT > "$DATA/learnings/HOT.md"
printf '%s\n' NEVER-READ-NOTE-BODY > "$DATA/learnings/note.md"
printf '%s\n' MONOLITH-CONTENT > "$DATA/learnings.md"

# No harness process exists in the fixture's ancestry as seen through ps,
# so the real lock refuses and startup never launches the network stage.
mkdir "$TMP_ROOT/fakebin"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$TMP_ROOT/fakebin/ps"
chmod +x "$TMP_ROOT/fakebin/ps"

run_fixture() (
  cd "$TMP_ROOT/code"
  env -i HOME="$TMP_ROOT/home" TMPDIR="$TMP_ROOT" PATH="$TMP_ROOT/fakebin:/usr/bin:/bin" \
    FM_HOME="$TMP_ROOT/home" FM_ROOT_OVERRIDE="$TMP_ROOT/code" bash "$ROOT/bin/$1"
)

context() {
  local out
  out=$(run_fixture fm-session-start.sh 2>&1) || fail "session-start command failed: $out"
  assert_contains "$out" 'skipped (read-only session)' 'startup must stay on the offline path'
  assert_contains "$out" 'NEXT STEP' 'startup must complete the digest'
  printf '%s\n' "$out"
}

test_fallbacks() {
  local out
  printf '%s\n' COMPACT-CONTENT > "$DATA/learnings/INDEX-compact.md"
  out=$(context)
  assert_contains "$out" HOT-CONTENT 'compact-only tree should include HOT'
  assert_contains "$out" COMPACT-CONTENT 'compact-only tree should not require the full index'
  printf '%s\n' FULL-INDEX-CONTENT > "$DATA/learnings/INDEX.md"
  out=$(context)
  assert_contains "$out" COMPACT-CONTENT 'compact index should win'
  assert_not_contains "$out" FULL-INDEX-CONTENT 'full index should not be emitted with compact'
  assert_not_contains "$out" MONOLITH-CONTENT 'monolith should not be emitted with tree'
  assert_not_contains "$out" NEVER-READ-NOTE-BODY 'individual note bodies are on demand'
  mv "$DATA/learnings/INDEX-compact.md" "$TMP_ROOT/compact.saved"
  out=$(context)
  assert_contains "$out" HOT-CONTENT 'full-index fallback should include HOT'
  assert_contains "$out" FULL-INDEX-CONTENT 'full index should be the first fallback'
  mv "$DATA/learnings/INDEX.md" "$TMP_ROOT/index.saved"
  out=$(context)
  assert_contains "$out" MONOLITH-CONTENT 'legacy monolith should be the final fallback'
  assert_not_contains "$out" HOT-CONTENT 'HOT alone should not hide the legacy monolith'
  mv "$DATA/learnings.md" "$TMP_ROOT/monolith.saved"
  out=$(context)
  assert_contains "$out" $'data/learnings.md\n--------------------------------------------------------------------------------\nABSENT' 'absence should be explicit'
  pass "startup chooses compact, full, legacy, then absent and never reads note bodies"
}

test_budget() {
  local out report
  printf '%s\n' CAPTAIN-FIRST > "$DATA/captain.md"
  printf '%s\n' SHARED-FIRST > "$DATA/captain-shared.md"
  printf '%s\n' 19 > "$TMP_ROOT/home/config/startup-memory-budget"
  printf '%s\n' IDX-PREFIX epilogue-must-not-print > "$DATA/learnings/INDEX-compact.md"
  out=$(context)
  assert_contains "$out" HOT-CONTENT 'HOT should use the remaining budget first'
  assert_contains "$out" 'IDX-PREFIX' 'index should get the remaining budget'
  assert_not_contains "$out" epilogue-must-not-print 'index exceeded the combined memory budget'
  assert_contains "$out" 'startup memory budget' 'the digest should disclose clipping'
  report=$(FM_HOME="$TMP_ROOT/home" bash "$ROOT/bin/fm-startup-memory-budget.sh" report)
  assert_contains "$report" 'file=data/learnings/HOT.md' 'accounting should see HOT'
  assert_contains "$report" 'file=data/learnings/INDEX-compact.md' 'accounting should see the same index'
  assert_contains "$report" 'budget_status=over-budget' 'accounting should report the candidate content before clipping'
  mv "$DATA/learnings/INDEX-compact.md" "$TMP_ROOT/oversized.saved"
  printf '%s\n' LEGACY-PREFIX epilogue-must-not-print > "$DATA/learnings.md"
  out=$(context)
  assert_contains "$out" 'LEGACY-PREFIX' 'remaining budget should apply to the monolith too'
  assert_not_contains "$out" epilogue-must-not-print 'legacy fallback should also be bounded'
  pass "startup reserves preference memory then clips learnings; accounting sees the selected files"
}

fm_test_run test_fallbacks test_budget
