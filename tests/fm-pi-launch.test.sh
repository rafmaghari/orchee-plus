#!/usr/bin/env bash
set -eu
if [ "$#" -eq 0 ]; then
  for case_name in health preflight temp node-path; do bash "$0" "$case_name"; done
  exit 0
fi
# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"
fixture=$(fm_test_tmproot fm-pi-launch)
trap fm_test_cleanup EXIT
id="pi-probe-$$"
home="$fixture/home"
project="$fixture/project"
copy="$fixture/copy"
export TMPDIR="$fixture/pane temp"
mkdir "$TMPDIR"
fm_test_spawn_home "$home" pi
fm_test_spawn_brief "$home" "$id"
fm_git_init_commit "$project"
fm_git_add_origin "$project" "$fixture/origin.git"
git clone -q "$fixture/origin.git" "$copy"
fake=$(fm_test_make_spawn_fakebin "$fixture/fake")
mv "$fake/tmux" "$fake/tmux-stub"
export PANE_SCRIPT="$fixture/pane.sh" PANE_LOG="$fixture/pane.log"
export PANE_RECORD="$fixture/invocations" PANE_MODE="${1:-health}"
# This pane executes the real startup wrapper; the recording-only tmux stub
# must not synthesize a receipt for a process it did not launch.
export PANE_PATH="$fake:$PATH" FM_FAKE_PI_RECEIPT=0
# Model `#!/usr/bin/env node` without depending on a system Node or Pi.
# A fresh pane sees the old Node first, but the spawner can run this Pi.
new_node_dir="$fixture/new node's bin"
if [ "$PANE_MODE" = node-path ]; then
  old_node_dir="$fixture/old-node"
  mkdir "$old_node_dir" "$new_node_dir"
  printf '%s\n' '#!/bin/sh' 'echo ERR_REQUIRE_ESM >&2' 'exit 1' > "$old_node_dir/node"
  printf '%s\n' '#!/bin/sh' 'exec /bin/bash "$@"' > "$new_node_dir/node"
  chmod +x "$old_node_dir/node" "$new_node_dir/node"
  export PATH="$new_node_dir:$PATH" PANE_PATH="$old_node_dir:$PANE_PATH"
fi
cat > "$fake/tmux" <<'SH'
#!/usr/bin/env bash
set -eu
if [ "$1" = send-keys ]; then
  for value in "$@"; do
    case "$value" in
      'export '*) printf '%s\n' "$value" >> "$PANE_SCRIPT" ;;
      ". '"*) printf '%s\n' "$value" | tee -a "$PANE_SCRIPT" > "$PANE_SCRIPT.source" ;;
      Enter)
        if [ "$#" -eq 4 ] && [ -f "$PANE_SCRIPT.source" ]; then
          if [ ! -e "$PANE_SCRIPT.started" ]; then
            : > "$PANE_SCRIPT.started"
            PATH="$PANE_PATH" /bin/bash "$PANE_SCRIPT" > "$PANE_LOG" 2>&1 &
          fi
        fi
        ;;
    esac
  done
fi
exec "$(dirname "$0")/tmux-stub" "$@"
SH
if [ "$PANE_MODE" = node-path ]; then
  printf '%s\n' '#!/usr/bin/env node' > "$fake/pi"
else
  printf '%s\n' '#!/usr/bin/env bash' > "$fake/pi"
fi
cat >> "$fake/pi" <<'SH'
case "$1" in
  --help) exit 0 ;;
  --version)
    printf 'version:%s:%s\n' "$PATH" "$GOTMPDIR" >> "$PANE_RECORD"
    [ "$PANE_MODE" != preflight ]
    exit $? ;;
esac
printf 'launch:%s:%s\n' "$PATH" "$GOTMPDIR" >> "$PANE_RECORD"
if [ "$PANE_MODE" = temp ] || [ "$PANE_MODE" = node-path ]; then
  # Stay alive through the assertion, not for a guessed startup interval.
  for ((poll=0; poll<300; poll++)); do
    [ ! -e "$PANE_RECORD.release" ] || break
    sleep 0.1
  done
fi
exit 0
SH
# Reject the old fixed path before it can create anything outside the fixture.
cat > "$fake/mkdir" <<'SH'
#!/usr/bin/env bash
for arg in "$@"; do
  case "$arg" in /tmp/fm-pi-probe-*) printf '%s\n' "$arg" >> "$PANE_RECORD.escaped"; exit 1 ;; esac
done
exec /bin/mkdir "$@"
SH
chmod +x "$fake/tmux" "$fake/pi" "$fake/mkdir"
rc=0
out=$(fm_test_run_spawn "$home" "$copy" "$fake" "$id" "$project" --backend tmux --scout) || rc=$?
: > "$PANE_RECORD.release"
if [ -f "$PANE_RECORD.escaped" ]; then
  fail 'spawn tried to create a fixed /tmp task or launch directory'
fi
case "$PANE_MODE" in
  health)
    assert_contains "$out" 'harness exited during startup' "early exit was not diagnosed: $out"
    [ "$rc" != 0 ] || fail 'spawn returned success after Pi exited'
    version=$(awk '/^version:/ {sub(/^version:/, ""); print; exit}' "$PANE_RECORD")
    launch=$(awk '/^launch:/ {sub(/^launch:/, ""); print; exit}' "$PANE_RECORD")
    [ -n "$version" ] && [ "$version" = "$launch" ] || fail 'probe and launch used different worker environments'
    pass 'spawn rejects Pi returning to the shell even when it exited zero'
    ;;
  preflight)
    assert_contains "$out" '--version failed in the worker shell' "preflight error was not diagnosed: $out"
    [ "$rc" != 0 ] || fail 'spawn returned success after a failed version probe'
    if grep -q '^launch:' "$PANE_RECORD"; then fail 'failed preflight did not stop the worker'; fi
    pass 'failed worker-shell version probe prevents the harness launch'
    ;;
  temp)
    [ "$rc" = 0 ] || fail "healthy Pi failed to spawn: $out"
    tasktmp=$(awk '/^tasktmp=/ {sub(/^tasktmp=/, ""); print; exit}' "$home/state/$id.meta")
    [[ "$tasktmp" == "$TMPDIR/"* ]] || fail "tasktemp escaped TMPDIR: $tasktmp"
    [ -d "$tasktmp/gotmp" ] || fail 'task Go temp not created'
    assert_contains "$(< "$PANE_SCRIPT.source")" "$tasktmp/launch/" 'launch file did not stage under TMPDIR'
    [ ! -e "/tmp/fm-$id" ] || fail 'fixed task root created under /tmp'
    pass 'healthy Pi launches; task temp and staged launch both follow a TMPDIR with spaces'
    ;;
  node-path)
    [ "$rc" = 0 ] || fail "Pi did not launch with the spawner's Node: $out"
    for phase in version launch; do
      prefix="$phase:$new_node_dir:$old_node_dir:"
      record=$(awk -v phase="$phase:" 'index($0, phase) == 1 {print; exit}' "$PANE_RECORD")
      [[ "$record" == "$prefix"* ]] || fail "Pi $phase did not prepend the spawner's Node directory to the pane PATH: $record"
    done
    pass "Pi prepends the spawner's Node for both the version probe and launch"
    ;;
esac
