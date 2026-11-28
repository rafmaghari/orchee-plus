# shellcheck shell=bash
# Read ordered home addenda. Both the scaffold and spawn lint read the same
# active rules; an old scaffold cannot keep an expired rule alive.
fm_brief_addenda() {  # <config-dir> <registry-name>
  local config=$1 repo=$2 file
  for file in "$config/brief-addendum.md" "$config/brief-addendum.d/$repo.md"; do
    if [[ "$file" == "$config/brief-addendum.d/"* ]]; then
      case "$repo" in ''|.|..|*/*) continue ;; esac
    fi
    [ -e "$file" ] || [ -L "$file" ] || continue
    [ -f "$file" ] && cat -- "$file" || return 1
    printf '\n'
  done
  file="$config/brief-addendum.temp.md"
  [ -e "$file" ] || [ -L "$file" ] || return 0
  [ -f "$file" ] || return 1
  awk -v today="${FM_TEMP_RULES_TODAY:-$(date +%F)}" -v repo="$repo" '
    /^- \[expires: [^]]+\] \[repo: [^]]+\] / {
      expiry = $0; sub(/^- \[expires: /, "", expiry); sub(/\].*$/, "", expiry)
      scope = $0; sub(/^- \[expires: [^]]+\] \[repo: /, "", scope); sub(/\].*$/, "", scope)
      active = (scope == "all" || scope == repo) &&
        (expiry == "until-cleared" || expiry ~ /^job:[a-z0-9-]+$/ ||
          (expiry ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && expiry >= today))
      if (active) print
      next
    }
    active && /^[[:blank:]]*<!-- forbid:/ { print }
    { active = 0 }
  ' "$file"
}
