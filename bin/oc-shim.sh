#!/usr/bin/env bash
# Shared executable for the curated oc-*.sh aliases. This is not a dispatcher
# for arbitrary names passed as arguments.
set -eu

case ${0##*/} in
  oc-shim.sh) printf '%s\n' 'Invoke a supported bin/oc-<command>.sh alias.' >&2; exit 64 ;;
  oc-*.sh) ;;
  *) exit 64 ;;
esac
name=${0##*/}
bin=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# Read exported variable names, not line-delimited NAME=value pairs: values
# can include newlines, equals signs or (intentionally) no bytes at all.
while IFS= read -r key; do
  case "$key" in
    *[!A-Za-z0-9_]*) continue ;;
    OC_*) export "FM_${key#OC_}=${!key}" ;;
  esac
done < <(compgen -e OC_)
# shellcheck source=bin/fm-home-lib.sh
. "$bin/fm-home-lib.sh"
fm_home_guard_overrides || exit 1
exec "$bin/fm-${name#oc-}" "$@"
