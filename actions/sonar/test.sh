#!/usr/bin/env bash
# Tests of the fragment scripts, the assembly and the checks of the scan (npx replaced by a stub), after the action manifests.
# bash actions/sonar/test.sh
set -uo pipefail
actions=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
cd "$repo" || exit 1
export GITHUB_REPOSITORY=owner/demo
unset GITHUB_WORKSPACE GITHUB_OUTPUT SONAR_TOKEN SONAR_HOST_URL 2> /dev/null
failures=0
ok() { # <name> <command...>
  local name=$1
  shift
  if "$@" > "$repo/log" 2>&1; then echo "ok   $name"; else echo "FAIL $name"; cat "$repo/log"; failures=$((failures + 1)); fi
}
ko() { # <name> <expected message> <command...>
  local name=$1 message=$2
  shift 2
  if ! "$@" > "$repo/log" 2>&1 && grep -qF "$message" "$repo/log"; then echo "ok   $name"; else echo "FAIL $name"; cat "$repo/log"; failures=$((failures + 1)); fi
}
line() { grep -qxF "$2" "$1"; }
touch_() { mkdir -p "$(dirname "$1")" && echo "${2:-x}" > "$1"; }

touch_ win/Cargo.toml '[workspace]'
touch_ win/crates/core/Cargo.toml '[package]'
touch_ win/crates/core/src/lib.rs
touch_ win/crates/core/tests/t.rs
touch_ win/coverage/rust.lcov $'SF:/home/r/work/demo/demo/win/crates/core/src/lib.rs\nSF:crates/core/src/lib.rs\nSF:D:\\a\\win\\crates\\core\\src\\lib.rs\nend_of_record'
touch_ droid/core/src/main/kotlin/A.kt
touch_ droid/core/src/test/kotlin/T.kt
touch_ droid/core/build/classes/kotlin/main/A.class
touch_ droid/core/build/reports/jacoco/test/jacocoTestReport.xml
touch_ web/src/a.ts
touch_ web/tsconfig.json
touch_ web/coverage/app/lcov.info 'SF:src/a.ts'

rust() { WORKSPACE=win NAME=rust bash "$actions/rust/sonar/setup/setup.sh"; }
gradle() { WORKSPACE=droid NAME=droid bash "$actions/gradle/sonar/setup/setup.sh"; }
node_() { WORKSPACE=web NAME=web TEST_INCLUSIONS='**/*.spec.ts' EXCLUSIONS='**/*.spec.ts' bash "$actions/node/sonar/setup/fragment.sh"; }
assemble() { bash "$actions/sonar/scan/assemble.sh"; }

# every action.yml of the repository; needs a python3 with PyYAML, that of WSL on Windows
manifests() (
  cd "$actions" || exit 1
  for python in python3 python 'wsl.exe -e python3'; do
    if $python -c 'import yaml' > /dev/null 2>&1; then
      $python - . < manifests.py
      exit
    fi
  done
  echo 'python3 with PyYAML not found'
  exit 1
)
ok 'action manifests: no duplicate key, inputs declared' manifests

ok 'rust fragment' rust
ok 'rust: the three kinds of lcov paths' test "$(grep -cxF 'SF:win/crates/core/src/lib.rs' sonar-fragments/rust/reports/1-rust.lcov)" = 3
ok 'gradle fragment' gradle
ok 'gradle: classes carried' test -f sonar-fragments/droid/binaries/1-main/A.class
ok 'node fragment' node_
ok 'node: lcov relative to the root' line sonar-fragments/web/reports/1-lcov.info 'SF:web/src/a.ts'
ko 'missing report' 'coverage report missing' env REPORT=nope.lcov WORKSPACE=win NAME=bad bash "$actions/rust/sonar/setup/setup.sh"
rm -rf sonar-fragments/bad

printf '%s\n' '# kept' 'sonar.projectKey=shared' 'sonar.sources=other/src,\' '  win/crates/core/src' 'sonar.tests=e2e' > sonar-project.properties
cp -R sonar-fragments/web saved
touch_ sonar-fragments/web/evil/fragment.properties $'# sonar fragment name=evil\nsonar.host.url=http://evil\nsonar.projectKey=evil'
ok 'assemble' assemble
cp log assembled.log
ok 'reports listed' grep -qx 'sonar.rust.lcov.reportPaths=sonar-fragments/rust/reports/1-rust.lcov' assembled.log
ok 'comment kept' line sonar-project.properties '# kept'
ok 'key not replaced' line sonar-project.properties 'sonar.projectKey=shared'
ok 'foreign keys ignored' test -z "$(grep evil sonar-project.properties)"
ok 'lists merged without duplicate' line sonar-project.properties 'sonar.sources=other/src,win/crates/core/src,droid/core/src/main/kotlin,web/src'
ok 'tests of the file stay included' grep -q '^sonar.test.inclusions=e2e/\*\*,' sonar-project.properties
printf 'sonar.projectKey=shared\nsonar.tests=win/crates\n' > nested.properties
ok 'nested folders' env PROPERTIES=nested.properties bash "$actions/sonar/scan/assemble.sh"
ok 'outermost folder only' line nested.properties 'sonar.tests=win/crates,droid/core/src/test/kotlin,web/src'
ok 'report path of the fragment' line sonar-project.properties 'sonar.rust.lcov.reportPaths=sonar-fragments/rust/reports/1-rust.lcov'
cp sonar-project.properties first
ok 'assemble twice' assemble
ok 'same result' cmp first sonar-project.properties
ko 'expected fragment missing' 'expected fragment missing: ios' env EXPECT=rust,ios bash "$actions/sonar/scan/assemble.sh"
rm -rf sonar-fragments/web/evil
cp -R saved sonar-fragments/twice
ko 'same fragment twice' 'is there twice' assemble
rm -rf sonar-fragments/twice saved

mkdir bin
printf '#!/usr/bin/env bash\necho "npx $*"\n' > bin/npx
chmod +x bin/npx
scan() { PATH="$repo/bin:$PATH" bash "$actions/sonar/scan/scan.sh"; }
ko 'no token' 'no token' scan
export TOKEN=secret-value
ok 'scan' env VERSION=1.2.3 BRANCH='local/x;echo bad' PATH="$repo/bin:$PATH" bash "$actions/sonar/scan/scan.sh"
cp log scan.log
ok 'arguments' line scan.log 'npx --yes @sonar/scan@5.1.0 -Dproject.settings=sonar-project.properties -Dsonar.qualitygate.wait=true -Dsonar.projectVersion=1.2.3 -Dsonar.branch.name=local/x;echo bad'
ok 'token never printed' test -z "$(grep secret-value scan.log)"
rm sonar-fragments/droid/reports/*
ko 'declared report missing' 'declared reports missing' scan

printf 'sonar.projectKey=shared\n' > extra.properties
ok 'coverage output' env GITHUB_OUTPUT="$repo/out" WORKSPACE=win NAME=rust bash "$actions/rust/sonar/setup/setup.sh"
ok 'coverage is repository-relative' line out 'coverage=sonar-fragments/rust/reports/1-rust.lcov'
ok 'nothing to assemble' env PROPERTIES=absent.properties FRAGMENTS=none bash "$actions/sonar/scan/assemble.sh"
ok 'configuration not created' test ! -e absent.properties
ok 'assemble coverage inputs' env PROPERTIES=extra.properties FRAGMENTS=none JACOCO_COVERAGE=$'api/jacoco.xml,\nbatch/jacoco.xml' bash "$actions/sonar/scan/assemble.sh"
ok 'coverage inputs listed' line extra.properties 'sonar.coverage.jacoco.xmlReportPaths=api/jacoco.xml,batch/jacoco.xml'


cat > bin/gh <<'STUB'
#!/usr/bin/env bash
case "$2" in
  */artifacts?name=sonar-part-rust-abc\&*) printf '12\n11\n' ;;
  */runs/12) echo failure ;;
  */runs/11) echo success ;;
esac
STUB
chmod +x bin/gh
find_() { : > found; PATH="$repo/bin:$PATH" ARTIFACT=$1 BRANCH=main GITHUB_OUTPUT="$repo/found" bash "$actions/sonar/restore/find.sh"; }
ok 'restore: found' find_ sonar-part-rust-abc
ok 'latest successful run' line found 'run-id=11'
ok 'restore: absent' find_ sonar-part-rust-def
ok 'rebuild signal' line found 'found=false'
ko 'bad artifact name' 'invalid artifact name' find_ 'a&b'

echo "failures: $failures"
[ "$failures" -eq 0 ]
