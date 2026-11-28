#!/usr/bin/env bash
# Fetch static input for a private PR review. Only GET requests, never a checkout.
# Usage: fm-sniff-input.sh https://github.com/<owner>/<repo>/pull/<number>
set -euo pipefail
url=${1:-}
if [ "$#" != 1 ] || ! [[ "$url" =~ ^https://github\.com/([a-zA-Z0-9-]+)/([a-zA-Z0-9_.-]+)/pull/([1-9][0-9]*)$ ]] ||
   [[ "${BASH_REMATCH[2]}" == . || "${BASH_REMATCH[2]}" == .. ]]; then
  echo "usage: fm-sniff-input.sh https://github.com/<owner>/<repo>/pull/<number>" >&2
  exit 2
fi
repo=${BASH_REMATCH[1]}/${BASH_REMATCH[2]}
number=${BASH_REMATCH[3]}
forge_json() {
  local reply encoded
  # gh-axi emits TOON, not JSON. Request a scalar with a safe alphabet and
  # accept only the complete, untruncated envelope before decoding it.
  reply=$(gh-axi api GET "$1" --full --jq '@base64') || return
  encoded=$(LC_ALL=C awk '
    NR == 1 && $0 == "api_response:" { header=1 }
    NR == 2 && /^  body: [A-Za-z0-9+\/=]+$/ { body=substr($0, 9) }
    NR == 3 && $0 == "  truncated: false" { complete=1 }
    END { if (NR != 3 || !header || !body || !complete) exit 1; print body }
  ' <<< "$reply") || { echo 'error: missing or truncated GitHub API response' >&2; return 1; }
  jq -Rcer '@base64d | fromjson' <<< "$encoded"
}

pr=$(forge_json "/repos/$repo/pulls/$number")
base=$(jq -er --arg repo "$repo" 'select((.base.repo.full_name | ascii_downcase) == ($repo | ascii_downcase)) | .base.sha | select(test("^[a-f0-9]{40}$"))' <<< "$pr")
head=$(jq -er '.head.sha | select(test("^[a-f0-9]{40}$"))' <<< "$pr")
diff=$(forge_json "/repos/$repo/compare/$base...$head")
# GitHub limits compare files to 300, even when commits are paginated.
jq -e --arg repo "$repo" --arg base "$base" --arg head "$head" --arg url "$url" \
  --argjson pr "$pr" '
  select(.files | type == "array") |
  {repo: $repo, url: $url, base: $base, head: $head, title: $pr.title,
   intent: $pr.body, files, possible_file_limit: (.files | length >= 300)}' <<< "$diff"
