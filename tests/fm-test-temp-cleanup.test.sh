#!/usr/bin/env bash
# Exercise the fixture library without invoking any runtime backend.
set -eu

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

fixture=$(fm_test_tmproot fm-test-cleanup-check)
mkdir -p "$fixture/checkout" "$fixture/home" "$fixture/owned"
git init -q "$fixture/checkout"
touch "$fixture/checkout/source" "$fixture/owned/file"
# The actual incident turned a failed allocation into the current directory.
# Stub allocation and intercept cleanup, so a regression cannot delete the repo.
if ! (
  cd "$fixture/checkout"
  fm_test_tmproot() { return 1; }
  failed=$(fm_test_tmproot fm-remote-secondmate-e2e) || true
  candidate=$(cd "$failed" && pwd -P)
  [ "$candidate" = "$fixture/checkout" ]
  find() { touch "$fixture/unexpected-find"; }
  rm() { touch "$fixture/unexpected-rm"; }
  ! fm_test_remove_tree "$candidate"
); then
  fail 'failed allocation became the git checkout and cleanup accepted it'
fi
assert_absent "$fixture/unexpected-find" 'cleanup tried to chmod the checkout'
assert_absent "$fixture/unexpected-rm" 'cleanup tried to remove the checkout'
assert_present "$fixture/checkout/source" 'checkout contents did not survive'
pass 'failed temp allocation cannot turn checkout into a cleanup target'

(
  HOME="$fixture/home"
  ln -s / "$fixture/escape"
  find() { touch "$fixture/unexpected-find"; }
  rm() { touch "$fixture/unexpected-rm"; }
  for candidate in '' / "$HOME" "$FM_TEST_TMPDIR" "$fixture/escape" "$fixture/escape/usr" "$fixture/../.."; do
    if fm_test_remove_tree "$candidate"; then
      fail "cleanup accepted unsafe target '$candidate'"
    fi
  done
)
assert_absent "$fixture/unexpected-find" 'cleanup traversed an unsafe target'
assert_absent "$fixture/unexpected-rm" 'cleanup called rm on an unsafe target'
pass 'cleanup refuses empty, root, home, the temp base, and paths escaping it'

chmod 500 "$fixture/owned"
fm_test_remove_tree "$fixture/owned"
assert_absent "$fixture/owned" 'valid fixture root was not removed'
pass 'cleanup still removes read-only fixture directories under the temp base'
