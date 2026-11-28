#!/usr/bin/env bash
# Run inside the worker's launch environment, not the supervisor's shell.
# The per-incarnation receipt identifies the process that execs Pi. Spawn
# checks this PID after a short observation window; this is a liveness check,
# not a guarantee that trust was accepted or the provider processed a turn.
set -eu
receipt=$1
node_dir=$2
shift 2
# shellcheck source=bin/fm-timeout-lib.sh
. "$(dirname "$0")/fm-timeout-lib.sh"
umask 077
# Prepend only the selected Node directory; keep the rest of the pane's PATH.
if [ -n "$node_dir" ]; then
  export PATH="$node_dir${PATH:+:$PATH}"
fi
# Only the timeout bookkeeping uses the private staging root. The probe
# gets exactly the TMPDIR (including unset) that the foreground Pi will get.
probe_env=(env -u TMPDIR)
if [ "${TMPDIR+x}" ]; then probe_env=(env "TMPDIR=$TMPDIR"); fi
if ! TMPDIR="${receipt%/*}" fm_run_timed 10 "${probe_env[@]}" "$1" --version >/dev/null; then
  printf 'preflight failed\n' > "$receipt"
  printf 'error: %s --version failed in the worker shell; check its PATH and Node runtime\n' "$1" >&2
  exit 1
fi
printf 'pid %s\n' "$$" > "$receipt"
exec "$@"
