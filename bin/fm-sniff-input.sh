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
pr=$(gh-axi api GET "/repos/$repo/pulls/$number" --full)
base=$(jq -er --arg repo "$repo" 'select((.base.repo.full_name | ascii_downcase) == ($repo | ascii_downcase)) | .base.sha | select(test("^[a-f0-9]{40}$"))' <<< "$pr")
head=$(jq -er '.head.sha | select(test("^[a-f0-9]{40}$"))' <<< "$pr")
diff=$(gh-axi api GET "/repos/$repo/compare/$base...$head" --full)
# GitHub limits compare files to 300, even when commits are paginated.
jq -e --arg repo "$repo" --arg base "$base" --arg head "$head" --arg url "$url" \
  --argjson pr "$pr" '
  select(.files | type == "array") |
  {repo: $repo, url: $url, base: $base, head: $head, title: $pr.title,
   intent: $pr.body, files, possible_file_limit: (.files | length >= 300)}' <<< "$diff"
