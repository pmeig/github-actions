#!/usr/bin/env bash
# The single scan: every declared report must exist, then the scanner runs from the folder of the properties file.
# Env: PROPERTIES, HOST, TOKEN (else SONAR_TOKEN), VERSION, BRANCH, WAIT, SCANNER_VERSION.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

properties=${PROPERTIES:-sonar-project.properties}
export SONAR_HOST_URL=${HOST:-${SONAR_HOST_URL:-http://sonar:9000}}
[ -z "${TOKEN:-}" ] || SONAR_TOKEN=$TOKEN
[ -n "${SONAR_TOKEN:-}" ] || fail "no token: input token or env SONAR_TOKEN"
export SONAR_TOKEN
[ -f "$properties" ] || fail "not found: $properties"
cd "$(dirname "$properties")"
file=$(basename "$properties")

missing=()
shopt -s globstar nullglob
while IFS= read -r report
do
  [ -n "$report" ] || continue
  if [[ "$report" == *[*?]* ]]
  then
    matches=($report)
    [ "${#matches[@]}" -gt 0 ] || missing+=("$report")
  else
    [ -e "$report" ] || missing+=("$report")
  fi
done < <(sed -e ':a' -e '/\\\r\{0,1\}$/{N;s/\\\r\{0,1\}\n[[:space:]]*//;ba' -e '}' "$file" | tr -d '\r' |
  sed -n -E 's/^[[:space:]]*sonar\.[A-Za-z0-9.]*[rR]eportPaths?[[:space:]]*=(.*)$/\1/p' | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
shopt -u globstar nullglob
[ "${#missing[@]}" -eq 0 ] || fail "declared reports missing: ${missing[*]}"

args=("-Dproject.settings=$file" "-Dsonar.qualitygate.wait=${WAIT:-true}")
[ -z "${VERSION:-}" ] || args+=("-Dsonar.projectVersion=$VERSION")
[ -z "${BRANCH:-}" ] || args+=("-Dsonar.branch.name=$BRANCH")
trap 'rm -rf .scannerwork' EXIT
npx --yes "@sonar/scan@${SCANNER_VERSION:-5.1.0}" "${args[@]}"
