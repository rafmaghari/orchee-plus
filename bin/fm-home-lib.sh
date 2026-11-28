#!/usr/bin/env bash
# Shared preflight for scripts accepting an explicit operational home.
# Call before applying an FM_HOME fallback or accessing operational paths.
fm_home_guard_overrides() {
  [ -n "${FM_HOME:-}" ] || return 0
  [ "${FM_ALLOW_EXTERNAL_HOME_OVERRIDES:-}" != 1 ] || return 0
  local name
  local -a overrides=()
  for name in FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE; do
    [ -z "${!name:-}" ] || overrides+=("$name" "${!name}")
  done
  [ "${#overrides[@]}" -ne 0 ] || return 0

  # Resolve existing symlink components even if the destination does not yet
  # exist. Compare paths by component, not by string prefix.
  python3 - "$FM_HOME" "${overrides[@]}" <<'PY'
import sys
from pathlib import Path

home, *overrides = sys.argv[1:]
for name, value in zip(overrides[::2], overrides[1::2]):
    try:
        root = Path(home).resolve()
        target = Path(value).resolve()
    except (OSError, RuntimeError, ValueError) as exc:
        sys.exit(f"error: cannot resolve {name}={value!r} against FM_HOME={home!r}: {exc}")
    if target != root and root not in target.parents:
        sys.exit(
            f"error: {name}={value!r} resolves to {str(target)!r}, outside "
            f"FM_HOME={home!r} ({str(root)!r}); unset the override or set "
            "FM_ALLOW_EXTERNAL_HOME_OVERRIDES=1 for an intentional external path"
        )
PY
}
