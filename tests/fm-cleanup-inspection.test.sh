#!/usr/bin/env bash
# Offline contract for the cleanup skill's report-only inspection path.
set -eu

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-cleanup-inspection)
BOOTSTRAP="$ROOT/bin/fm-bootstrap.sh"

inspect() {
  local fixture=$1
  shift
  # Disable the network phase on the baseline as well; an unknown subcommand
  # on an older checkout falls through to ordinary bootstrap.
  HOME="$fixture" FM_HOME="$fixture" FM_ROOT_OVERRIDE="$fixture" \
    PATH="$TMP_ROOT/fakebin:/usr/bin:/bin" FM_BOOTSTRAP_NETWORK=skip \
    FM_BOOTSTRAP_DETECT_ONLY=0 bash "$BOOTSTRAP" record-hygiene "$@"
}

test_report_without_startup_or_archive() {
  local fixture="$TMP_ROOT/owned" out before after
  mkdir -p "$fixture/state" "$fixture/data" "$TMP_ROOT/fakebin"
  printf '%s\n' 'fixture orphan' > "$fixture/state/orphan.status"
  touch -t 202001010000 "$fixture/state/orphan.status"
  printf '%s\n' 'kind=ship' > "$fixture/state/no-window.meta"
  # Normal startup would refuse this unsafe marker during backlog recovery.
  ln -s orphan.status "$fixture/state/pending.backlog-close"
  before=$(cd "$fixture" && cksum state/orphan.status state/no-window.meta && ls -aR state data)
  out=$(inspect "$fixture") || fail 'record inspection failed'
  assert_contains "$out" 'RECORD_HYGIENE: status log without metadata older than 24 hours: orphan' \
    'did not scan old status records without a bootstrap opt-in'
  assert_contains "$out" 'RECORD_HYGIENE: metadata has no tab: no-window' 'did not scan task metadata'
  assert_equals '2' "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 'ran unrelated bootstrap checks'
  after=$(cd "$fixture" && cksum state/orphan.status state/no-window.meta && ls -aR state data)
  assert_equals "$before" "$after" 'inspection changed fixture records'
  pass 'record-hygiene reports without archiving or running startup checks'
}

test_missing_state_is_not_clean() {
  local fixture="$TMP_ROOT/missing" out status=0
  mkdir -p "$fixture"
  out=$(inspect "$fixture" 2>&1) || status=$?
  assert_equals '1' "$status" 'missing state must not report successful inspection'
  assert_contains "$out" 'state directory unavailable' 'missing coverage was not explained'
  pass 'record-hygiene names missing state as an inspection failure'
}

fm_test_run test_report_without_startup_or_archive test_missing_state_is_not_clean
