#!/usr/bin/env bash
# Fragment of a cargo workspace (or single crate). Env: WORKSPACE, NAME, OUTPUT, CRATES, REPORT, EXCLUSIONS,
# COVERAGE_EXCLUSIONS, CLIPPY.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../../sonar/lib.sh"

fragment_init "${WORKSPACE:-.}" rust "${NAME:-}" "${OUTPUT:-}"

crates=$(items "${CRATES:-}")
if [ -z "$crates" ]
then
  crates=$(cd "${MODULE:-.}" && find . -name Cargo.toml -not -path '*/target/*' -not -path '*/node_modules/*' -exec grep -l '^\[package\]' {} + |
    sed 's#^\./##; s#/\{0,1\}Cargo\.toml$##; s#^$#.#' | LC_ALL=C sort)
fi
[ -n "$crates" ] || fail "no crate found in ${MODULE:-.}"

while IFS= read -r crate
do
  c=''
  [ "$crate" = . ] || c="$crate/"
  [ -d "$(pre "${c}src")" ] || fail "crate without src folder: $(pre "$crate")"
  add sonar.sources "$(pre "${c}src")"
  if [ -d "$(pre "${c}tests")" ]
  then
    add sonar.tests "$(pre "${c}tests")"
    add sonar.test.inclusions "$(pre "${c}tests/**")"
    add sonar.cpd.exclusions "$(pre "${c}tests/**")"
  fi
done <<< "$crates"

[ ! -f "$(pre Cargo.toml)" ] || add sonar.rust.cargo.manifestPaths "$(pre Cargo.toml)"
add sonar.rust.clippy.enabled "${CLIPPY:-false}"
add_prefixed sonar.exclusions "${EXCLUSIONS:-}"
add_prefixed sonar.coverage.exclusions "${COVERAGE_EXCLUSIONS:-}"

if [ "${REPORT:-}" != none ]
then
  reports=$(items "${REPORT:-}")
  if [ -z "$reports" ]
  then
    for candidate in coverage/rust.lcov coverage/lcov.info lcov.info target/llvm-cov/lcov.info
    do
      if [ -f "$(pre "$candidate")" ]; then reports=$candidate; break; fi
    done
  fi
  [ -n "$reports" ] || fail "no lcov report found in ${MODULE:-.} (input report, 'none' for a module without coverage)"
  while IFS= read -r report
  do
    [ -f "$(pre "$report")" ] || fail "coverage report missing: $(pre "$report")"
    carry_lcov sonar.rust.lcov.reportPaths "$(pre "$report")"
  done <<< "$reports"
fi
fragment_write
