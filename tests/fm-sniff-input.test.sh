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
  'api GET /repos/owner/widget/pulls/17 --full --jq @base64')
    json='{"base":{"sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","repo":{"full_name":"owner/widget"}},"head":{"sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},"body":"Intent\n  truncated: true"}' ;;
  'api GET /repos/owner/widget/compare/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa...bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb --full --jq @base64')
    json='{"files":[{"filename":"README.md","patch":"@@ fixture"}]}' ;;
  *) echo 'fixture: expected read-only API calls requesting the TOON base64 envelope' >&2; exit 42 ;;
esac
encoded=$(jq -r '@base64' <<< "$json")
printf 'api_response:\n  body: %s\n  truncated: %s\n' "$encoded" "${SNIFF_TRUNCATED:-false}"
STUB
chmod +x "$tmp/bin/gh-axi"
for arg in --fix https://github.com/owner/widget/issues/17 'https://github.com/owner/widget/pull/17?x=y'; do
  if "$ROOT/bin/fm-sniff-input.sh" "$arg" > /dev/null 2> "$tmp/error"; then exit 1; fi
  grep -Fq 'usage:' "$tmp/error" || { echo 'expected malformed input refusal'; exit 1; }
done
[ ! -e "$SNIFF_CALLS" ]
"$ROOT/bin/fm-sniff-input.sh" https://github.com/owner/widget/pull/17 > "$tmp/out"
jq -e '.base == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" and .head == "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" and .files[0].filename == "README.md" and .intent == "Intent\n  truncated: true"' "$tmp/out"
[ "$(wc -l < "$SNIFF_CALLS" | tr -d ' ')" = 2 ]
if SNIFF_TRUNCATED=true "$ROOT/bin/fm-sniff-input.sh" https://github.com/owner/widget/pull/17 > "$tmp/truncated" 2> "$tmp/error"; then
  echo 'accepted a truncated forge reply'; exit 1
fi
[ ! -s "$tmp/truncated" ]
echo 'ok - exact PR URL, GET-only TOON transport, pinned input, truncated response refused'
