#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-sniff-input.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
export FM_HOME=$tmp
mkdir -p "$tmp/bin"
export SNIFF_CALLS="$tmp/calls"
export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/gh-axi" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SNIFF_CALLS"
case "$*" in
  'api GET /repos/owner/widget/pulls/17 --full')
    printf '%s\n' '{"base":{"sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","repo":{"full_name":"owner/widget"}},"head":{"sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}}' ;;
  'api GET /repos/owner/widget/compare/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa...bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb --full')
    printf '%s\n' '{"files":[{"filename":"README.md","patch":"@@ fixture"}]}' ;;
  *) exit 42 ;;
esac
STUB
chmod +x "$tmp/bin/gh-axi"
for arg in --fix https://github.com/owner/widget/issues/17 'https://github.com/owner/widget/pull/17?x=y'; do
  if "$ROOT/bin/fm-sniff-input.sh" "$arg" > /dev/null 2> "$tmp/error"; then exit 1; fi
  grep -Fq 'usage:' "$tmp/error" || { echo 'expected malformed input refusal'; exit 1; }
done
[ ! -e "$SNIFF_CALLS" ]
"$ROOT/bin/fm-sniff-input.sh" https://github.com/owner/widget/pull/17 > "$tmp/out"
jq -e '.base == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" and .head == "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" and .files[0].filename == "README.md"' "$tmp/out"
[ "$(wc -l < "$SNIFF_CALLS" | tr -d ' ')" = 2 ]
echo 'ok - exact PR URL only, GET only, and base/head-pinned static input'
