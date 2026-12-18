#!/usr/bin/env bash
# Fragment of a Gradle build (JVM or Android, Kotlin and Java). Env: WORKSPACE, NAME, OUTPUT, MODULES, SOURCE_SETS,
# REPORT, BINARIES, TEST_BINARIES, EXCLUSIONS, COVERAGE_EXCLUSIONS.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../../sonar/lib.sh"

fragment_init "${WORKSPACE:-.}" gradle "${NAME:-}" "${OUTPUT:-}"

modules=$(items "${MODULES:-}")
if [ -z "$modules" ]
then
  modules=$(cd "${MODULE:-.}" && find . \( -name build -o -name .gradle -o -name node_modules \) -prune -o -type d \( -path '*/src/main' -o -path '*/src/test' \) -print |
    sed 's#^\./##; s#/\{0,1\}src/[a-z]*$##; s#^$#.#' | LC_ALL=C sort -u)
fi
[ -n "$modules" ] || fail "no gradle module with sources in ${MODULE:-.}"

# <key> <folder>...: carries the existing folders
binaries() {
  local key=$1 folder
  shift
  for folder in "$@"
  do
    [ -d "$folder" ] || continue
    carry "$folder" binaries
    add "$key" "$COPY"
  done
}

found=''
while IFS= read -r module
do
  m=''
  [ "$module" = . ] || m="$module/"
  tests=false
  for language in kotlin java
  do
    for set in $(items "${SOURCE_SETS:-main}")
    do
      [ ! -d "$(pre "${m}src/$set/$language")" ] || add sonar.sources "$(pre "${m}src/$set/$language")"
    done
    if [ -d "$(pre "${m}src/test/$language")" ]
    then
      tests=true
      add sonar.tests "$(pre "${m}src/test/$language")"
      add sonar.test.inclusions "$(pre "${m}src/test/$language/**")"
      add sonar.cpd.exclusions "$(pre "${m}src/test/$language/**")"
    fi
  done

  build=$(pre "${m}build")
  if [ -z "${BINARIES:-}" ]
  then
    binaries sonar.java.binaries "$build/classes/kotlin/main" "$build/classes/java/main" \
      "$build/intermediates/built_in_kotlinc/debug/compileDebugKotlin/classes" "$build/tmp/kotlin-classes/debug" \
      "$build"/intermediates/javac/debug/*/classes
    binaries sonar.java.test.binaries "$build/classes/kotlin/test" "$build/classes/java/test" \
      "$build/intermediates/built_in_kotlinc/debugUnitTest/compileDebugUnitTestKotlin/classes" "$build/tmp/kotlin-classes/debugUnitTest"
  fi

  if [ -z "${REPORT:-}" ]
  then
    own=''
    if [ -d "$build/reports/jacoco" ]
    then
      own=$(find "$build/reports/jacoco" -name '*.xml' | LC_ALL=C sort)
    fi
    [ -n "$own" ] || [ "$tests" = false ] || fail "no jacoco XML report under $build/reports/jacoco (input report, 'none' for a build without coverage)"
    found+="$own"$'\n'
  fi
done <<< "$modules"

if [ -n "${BINARIES:-}" ]
then
  while IFS= read -r folder
  do
    [ -d "$(pre "$folder")" ] || fail "compiled classes missing: $(pre "$folder")"
    binaries sonar.java.binaries "$(pre "$folder")"
  done < <(items "$BINARIES")
  while IFS= read -r folder
  do
    [ -z "$folder" ] || binaries sonar.java.test.binaries "$(pre "$folder")"
  done < <(items "${TEST_BINARIES:-}")
fi
[ -n "${VALUES[sonar.java.binaries]:-}" ] || echo "::warning title=sonar::${MODULE:-.}: no compiled classes found (input binaries)"

add_prefixed sonar.exclusions "${EXCLUSIONS:-}"
add_prefixed sonar.coverage.exclusions "${COVERAGE_EXCLUSIONS:-}"

if [ "${REPORT:-}" != none ]
then
  if [ -n "${REPORT:-}" ]
  then
    found=''
    while IFS= read -r report; do found+="$(pre "$report")"$'\n'; done < <(items "$REPORT")
  fi
  while IFS= read -r report
  do
    [ -n "$report" ] || continue
    [ -f "$report" ] || fail "coverage report missing: $report"
    carry "$report" reports
    add sonar.coverage.jacoco.xmlReportPaths "$COPY"
  done <<< "$found"
fi
fragment_write
