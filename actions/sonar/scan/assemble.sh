#!/usr/bin/env bash
# First step of the scan action: completes PROPERTIES (created when missing) with every fragment found under FRAGMENTS. Lists are merged, a value
# already written is never replaced. Only the keys below are read from a fragment: a fragment comes from an artifact
# or a cache and must not be able to set the host or the token.
# Env: PROPERTIES, FRAGMENTS, EXPECT (names that must be there), KEY, and JACOCO_COVERAGE, JAVASCRIPT_COVERAGE,
# RUST_COVERAGE: coverage outputs of setups without a fragment (comma lists, repository-relative).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

properties=${PROPERTIES:-sonar-project.properties}
fragments=${FRAGMENTS:-sonar-fragments}
lists=' sonar.sources sonar.tests sonar.test.inclusions sonar.exclusions sonar.coverage.exclusions sonar.cpd.exclusions sonar.java.binaries sonar.java.test.binaries sonar.java.libraries sonar.coverage.jacoco.xmlReportPaths sonar.javascript.lcov.reportPaths sonar.rust.lcov.reportPaths sonar.rust.cargo.manifestPaths sonar.typescript.tsconfigPaths '
scalars=' sonar.rust.clippy.enabled '

files=()
if [ -d "$fragments" ]
then
  while IFS= read -r file; do files+=("$file"); done < <(find "$fragments" -name fragment.properties | LC_ALL=C sort)
fi

declare -A found=()
for file in "${files[@]}"
do
  name=$(sed -n '1s/^# sonar fragment name=//p' "$file" | tr -d '\r')
  [ -n "$name" ] || fail "not a sonar fragment: $file"
  [ -z "${found[$name]+x}" ] || fail "fragment '$name' is there twice: ${found[$name]} and $file"
  found[$name]=$file
  echo "sonar fragment: $name ($file)"
done
for name in $(items "${EXPECT:-}")
do
  [ -n "${found[$name]+x}" ] || fail "expected fragment missing: $name"
done

extra=()
for pair in "sonar.coverage.jacoco.xmlReportPaths=${JACOCO_COVERAGE:-}" "sonar.javascript.lcov.reportPaths=${JAVASCRIPT_COVERAGE:-}" \
  "sonar.rust.lcov.reportPaths=${RUST_COVERAGE:-}"
do
  list=$(items "${pair#*=}" | paste -sd, -)
  [ -z "$list" ] || extra+=("${pair%%=*}=$list")
done
if [ "${#files[@]}" -eq 0 ] && [ "${#extra[@]}" -eq 0 ]
then
  echo "no fragment under $fragments, no coverage input: configuration scanned as is"
  exit 0
fi
mkdir -p "$(dirname "$properties")"
base=$(realpath "$(dirname "$properties")")
if [ ! -f "$properties" ]
then
  key=${KEY:-${GITHUB_REPOSITORY:-}}
  key=${key#*/}
  [ -n "$key" ] || fail "no $properties and no input key"
  printf 'sonar.projectKey=%s\nsonar.projectName=%s\nsonar.sourceEncoding=UTF-8\n' "$key" "$key" > "$properties"
fi

# fragment paths are relative to the root, sonar reads them from the folder of the properties file
[ "$base" = "$(pwd -P)" ] || fail "with fragments, the properties file must be at the repository root: $properties"

merged=$(mktemp)
trap 'rm -f "$merged"' EXIT
for file in "${files[@]}"
do
  dir=$(realpath --relative-to="$base" "$(dirname "$file")")
  tr -d '\r' < "$file" | DIR="$dir" awk '!/^#/ { while ((i = index($0, "@fragment@")) > 0) $0 = substr($0, 1, i - 1) ENVIRON["DIR"] substr($0, i + 10); print }' >> "$merged"
done

[ "${#extra[@]}" -eq 0 ] || printf '%s\n' "${extra[@]}" >> "$merged"
result=$(mktemp)
awk -v lists="$lists" -v scalars="$scalars" -v excluded="$(realpath -m --relative-to="$base" "$fragments")" '
  function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
  function append(key, csv,   n, i, part, item) {
    n = split(csv, part, ",")
    for (i = 1; i <= n; i++) {
      item = trim(part[i])
      if (item != "" && !((key, item) in seen)) { seen[key, item] = 1; value[key] = value[key] == "" ? item : value[key] "," item }
    }
  }
  function keyof(line) { return index(line, "=") ? trim(substr(line, 1, index(line, "=") - 1)) : "" }
  function outermost(key,   n, i, j, part, kept, inside) {
    n = split(value[key], part, ",")
    for (i = 1; i <= n; i++) {
      inside = 0
      for (j = 1; j <= n; j++) if (i != j && index(part[i], part[j] "/") == 1) inside = 1
      if (!inside) kept = kept == "" ? part[i] : kept "," part[i]
    }
    if (n) value[key] = kept
  }
  { sub(/\r$/, "") }
  # the properties file: continuation lines are joined
  FNR == NR {
    line = pending == "" ? $0 : pending trim($0)
    if (line ~ /\\$/ && line !~ /^[ \t]*[#!]/) { pending = substr(line, 1, length(line) - 1); next }
    pending = ""; text[++count] = line
    if (line !~ /^[ \t]*[#!]/ && (key = keyof(line)) != "") {
      present[key] = 1
      if (index(lists, " " key " ")) { at[key] = count; append(key, substr(line, index(line, "=") + 1)) }
    }
    next
  }
  # the fragments
  {
    key = keyof($0); rest = substr($0, index($0, "=") + 1)
    if (index(lists, " " key " ")) {
      if (!(key in added)) { added[key] = 1; order[++extra] = key }
      pendingItems[key] = pendingItems[key] "," rest
    } else if (index(scalars, " " key " ") && !(key in present)) { present[key] = 1; tail[++tails] = $0 }
  }
  END {
    # inclusions restrict every test folder: the ones written without any must stay whole
    if (("sonar.test.inclusions" in added) && value["sonar.test.inclusions"] == "" && value["sonar.tests"] != "") {
      n = split(value["sonar.tests"], part, ",")
      for (i = 1; i <= n; i++) append("sonar.test.inclusions", part[i] "/**")
    }
    for (i = 1; i <= extra; i++) append(order[i], pendingItems[order[i]])
    if (value["sonar.sources"] == ".") append("sonar.exclusions", excluded "/**")
    # a folder inside another one of the same list would be indexed twice
    outermost("sonar.sources"); outermost("sonar.tests")
    for (i = 1; i <= count; i++) {
      key = text[i] ~ /^[ \t]*[#!]/ ? "" : keyof(text[i])
      if (key in at) { if (at[key] == i) print key "=" value[key] } else print text[i]
    }
    for (i = 1; i <= extra; i++) if (!(order[i] in at) && value[order[i]] != "") print order[i] "=" value[order[i]]
    for (i = 1; i <= tails; i++) print tail[i]
  }' "$properties" "$merged" > "$result"
cat "$result" > "$properties"
rm -f "$result"
cat "$properties"

# the reports of the single scan, one `property=path` per line (the properties file holds them as comma lists)
reports=$(sed -n -E 's/^(sonar\.[A-Za-z0-9.]*[rR]eportPaths?)=(.*)$/\1 \2/p' "$properties" |
  awk '{ key = $1; sub(/^[^ ]+ /, ""); n = split($0, part, ","); for (i = 1; i <= n; i++) print key "=" part[i] }')
echo "::group::reports"
echo "$reports"
echo "::endgroup::"
if [ -n "${GITHUB_OUTPUT:-}" ]
then
  printf 'reports<<SONAR_REPORTS\n%s\nSONAR_REPORTS\n' "$reports" >> "$GITHUB_OUTPUT"
fi
