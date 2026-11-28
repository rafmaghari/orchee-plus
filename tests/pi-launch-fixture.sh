#!/usr/bin/env bash
# Model the startup receipt in recording-only pane fakes. The fake's caller
# stays alive until spawn returns. The real wrapper is tested independently.
fm_test_pi_launch_receipt() { # <captured launch command> <live stand-in pid>
  local receipt
  receipt=$(printf '%s\n' "$1" | awk -F "'" '{ for (i = 1; i < NF-1; i++) if ($i ~ /\/fm-pi-launch\.sh$/ && $(i+1) == " ") { print $(i+2); exit } }')
  case "$receipt" in
    /*/launch/pi.*.receipt) printf 'pid %s\n' "$2" > "$receipt" ;;
  esac
}
