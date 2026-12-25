# sonar report checks, only definitions: source it, nothing runs.

# <file>: the report paths declared in a properties file, one per line (continuation lines joined)
declared_reports() {
  sed -e ':a' -e '/\\\r\{0,1\}$/{N;s/\\\r\{0,1\}\n[[:space:]]*//;ba' -e '}' "$1" | tr -d '\r' |
    sed -n -E 's/^[[:space:]]*sonar\.[A-Za-z0-9.]*[rR]eportPaths?[[:space:]]*=(.*)$/\1/p' | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

# <file>: the declared reports that do not exist (globs without match too), one per line
missing_reports() {
  local report matches
  shopt -s globstar nullglob
  while IFS= read -r report
  do
    [ -n "$report" ] || continue
    if [[ "$report" == *[*?]* ]]
    then
      matches=($report)
      [ "${#matches[@]}" -gt 0 ] || echo "$report"
    else
      [ -e "$report" ] || echo "$report"
    fi
  done < <(declared_reports "$1")
  shopt -u globstar nullglob
}
