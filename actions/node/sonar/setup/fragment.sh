#!/usr/bin/env bash
# Fragment of a node module (input fragment: 'true' of this action). Env: as the generation of the action,
# plus NAME and OUTPUT.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../../sonar/lib.sh"

fragment_init "${WORKSPACE:-.}" node "${NAME:-}" "${OUTPUT:-}"

sources=$(items "${SOURCES:-src}")
while IFS= read -r folder
do
  [ -e "$(pre "$folder")" ] || fail "source folder missing: $(pre "$folder")"
done <<< "$sources"
add_prefixed sonar.sources "${SOURCES:-src}"

tests=$(items "${TESTS:-}")
if [ -z "$tests" ]
then
  for folder in test tests __tests__
  do
    if [ -d "$(pre "$folder")" ]; then tests=$folder; break; fi
  done
fi
tests=${tests:-$sources}
while IFS= read -r folder
do
  add sonar.tests "$(pre "$folder")"
done <<< "$tests"
add_prefixed sonar.test.inclusions "${TEST_INCLUSIONS:-}"
add_prefixed sonar.exclusions "${EXCLUSIONS:-}"
# tests next to the sources: a file cannot be both
[ "$tests" != "$sources" ] || add_prefixed sonar.exclusions "${TEST_INCLUSIONS:-}"
add_prefixed sonar.coverage.exclusions "${COVERAGE_EXCLUSIONS:-}"
[ ! -f "$(pre "${TSCONFIG:-tsconfig.json}")" ] || add sonar.typescript.tsconfigPaths "$(pre "${TSCONFIG:-tsconfig.json}")"

if [ "${LCOV:-}" != none ]
then
  reports=$(items "${LCOV:-}")
  if [ -z "$reports" ]
  then
    reports=$(cd "${MODULE:-.}" && find . -name lcov.info -not -path '*/node_modules/*' | sed 's#^\./##' | LC_ALL=C sort | head -n 1)
  fi
  [ -n "$reports" ] || fail "no lcov.info found in ${MODULE:-.} (input lcov, 'none' for a module without coverage)"
  while IFS= read -r report
  do
    [ -f "$(pre "$report")" ] || fail "coverage report missing: $(pre "$report")"
    carry_lcov sonar.javascript.lcov.reportPaths "$(pre "$report")"
  done <<< "$reports"
fi
fragment_write
