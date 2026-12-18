#!/usr/bin/env bash
# Tests of the scripts of android/e2e (adb replaced by a stub) and of the wiring of its manifest, after the action manifests (manifests.py).
# bash actions/android/e2e/test.sh
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
check() { # <name> <command...>
  local name=$1
  shift
  if "$@" > "$work/log" 2>&1; then echo "ok   $name"; else echo "FAIL $name"; cat "$work/log"; failures=$((failures + 1)); fi
}
fails() { # <name> <expected message> <command...>
  local name=$1 message=$2
  shift 2
  if ! "$@" > "$work/log" 2>&1 && grep -qF "$message" "$work/log"; then echo "ok   $name"; else echo "FAIL $name"; cat "$work/log"; failures=$((failures + 1)); fi
}
equals() { [ "$(cat "$1")" = "$2" ]; }

mkdir -p "$work/suite/flows" "$work/bin"
touch "$work/suite/flows/02-b.yaml" "$work/suite/flows/01-a.yaml" "$work/suite/flows/helper.txt"

list() { (cd "$work/suite" && GITHUB_OUTPUT="$work/out" bash "$here/list-flows.sh" "$1"); }
: > "$work/out"
check "list-flows: the files of the glob, sorted, in one line" bash -c "$(declare -f list); work='$work' here='$here'; list 'flows/*.yaml'"
check "list-flows: output line" equals "$work/out" "files=flows/01-a.yaml flows/02-b.yaml"
fails "list-flows: no match fails" "no flow matches" bash -c "cd '$work/suite' && GITHUB_OUTPUT='$work/out' bash '$here/list-flows.sh' 'none/*.yaml'"
fails "list-flows: no argument is a usage error" "usage" bash "$here/list-flows.sh"

cat > "$work/bin/adb" <<'STUB'
#!/usr/bin/env bash
[ "$1" = -s ] && [ "$2" = broken:5555 ] && exit 1
echo "log of $2"
STUB
chmod +x "$work/bin/adb"
check "logcat: one file per device, even when one adb fails" env PATH="$work/bin:$PATH" bash "$here/logcat.sh" "$work/report" "10.0.0.2:5555,broken:5555"
check "logcat: file of the first device" equals "$work/report/logcat-10_0_0_2_5555.txt" "log of 10.0.0.2:5555"
check "logcat: file of the failing device exists (empty)" test -f "$work/report/logcat-broken_5555.txt"
fails "logcat: no device is a usage error" "usage" bash "$here/logcat.sh" "$work/report"

# wiring: the last step stops the emulators whatever happens, and every input used by a step is declared (manifests.py checks the second)
check "manifest: emulator stop runs with always()" python3 - "$here/action.yml" <<'PY'
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]
last = steps[-1]
assert last["uses"].endswith("android/emulator/stop@main"), last
assert "always()" in str(last["if"]), last
PY
check "manifest: outputs devices, report, flows" python3 - "$here/action.yml" <<'PY'
import sys, yaml
assert set(yaml.safe_load(open(sys.argv[1]))["outputs"]) == {"devices", "report", "flows"}
PY

echo "$failures failure(s)"
exit $((failures > 0))
