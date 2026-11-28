#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

test_shim() {
  local tmp rc=0 target
  tmp=$(fm_test_tmproot oc-command-shims)
  FM_TEST_CLEANUP_DIRS+=("$tmp")
  trap fm_test_cleanup EXIT
  mkdir "$tmp/bin" "$tmp/elsewhere"
  for target in bootstrap brief capacity control crew-state inbox lock park project-mode send session-start spawn tasks-axi teardown wake-drain; do
    [ -x "$ROOT/bin/oc-$target.sh" ] && [ -x "$ROOT/bin/fm-$target.sh" ] ||
      fail "missing compatibility pair: $target"
    cp -P "$ROOT/bin/oc-$target.sh" "$tmp/bin/"
  done
  cp "$ROOT/bin/oc-shim.sh" "$ROOT/bin/fm-home-lib.sh" "$tmp/bin/"
  cat > "$tmp/bin/fm-send.sh" <<'SH'
#!/usr/bin/env bash
printf '<%s>\n' "$PWD" "$FM_HOME" "$FM_ROOT_OVERRIDE" "$FM_STATE_OVERRIDE" "$FM_KEEP" "$FM_EMPTY" "$@"
exit 23
SH
  chmod +x "$tmp/bin/fm-send.sh"
  (
    cd "$tmp/elsewhere"
    env -i PATH="$PATH" OC_HOME="$tmp/home with spaces" FM_HOME=wrong \
      OC_ROOT_OVERRIDE="$tmp/code" FM_ROOT_OVERRIDE=wrong \
      OC_STATE_OVERRIDE=$'state\npath=literal' FM_STATE_OVERRIDE=wrong \
      OC_ALLOW_EXTERNAL_HOME_OVERRIDES=1 OC_EMPTY= FM_EMPTY=wrong FM_KEEP=kept \
      "$tmp/bin/oc-send.sh" 'two words' '' '--literal=a=b'
  ) > "$tmp/actual" || rc=$?
  [ "$rc" = 23 ] || fail "shim returned $rc, expected target exit 23"
  printf '<%s>\n' "$(cd "$tmp/elsewhere" && pwd -P)" "$tmp/home with spaces" "$tmp/code" \
    $'state\npath=literal' kept '' 'two words' '' '--literal=a=b' > "$tmp/expected"
  cmp -s "$tmp/expected" "$tmp/actual" || fail "shim changed cwd, arguments or exported values"
  pass "curated shims exist; exec preserves cwd, arguments, OC precedence, and exit status"
}

test_shim_refuses_an_external_home_override() {
  local tmp out
  tmp=$(fm_test_tmproot oc-home-override)
  FM_TEST_CLEANUP_DIRS+=("$tmp")
  trap fm_test_cleanup EXIT
  mkdir -p "$tmp/selected/state" "$tmp/other/state"
  if out=$(env -i PATH="$PATH" OC_HOME="$tmp/selected" FM_STATE_OVERRIDE="$tmp/other/state" \
    "$ROOT/bin/oc-lock.sh" acquire example 2>&1); then
    fail 'the curated command accepted a mismatched FM_STATE_OVERRIDE'
  fi
  assert_contains "$out" 'FM_STATE_OVERRIDE' 'refusal must identify the inherited override'
  assert_contains "$out" "$tmp/selected" 'refusal must identify the selected OC_HOME'
  assert_contains "$out" "$tmp/other/state" 'refusal must identify the other state path'
  pass 'the curated command guard also runs after OC-to-FM translation'
}

fm_test_run test_shim test_shim_refuses_an_external_home_override
