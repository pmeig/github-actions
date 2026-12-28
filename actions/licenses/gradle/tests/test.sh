#!/usr/bin/env bash
# Tests of actions/licenses/gradle: the functions of gradle.sh on Maven artifacts served by a local HTTP server (the gradle call of the action is not run).
# Usage: bash actions/licenses/gradle/tests/test.sh   (needs bash, jq, curl, unzip, zip and python3)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
gh_fail() { echo "FAIL (gh_fail): $*" >&2; exit 1; }
gh_error() { echo "error: $*" >&2; }
gh_info() { :; }
source "$here/../../licenses.sh"
source "$here/../gradle.sh"

work=$(mktemp -d)
server=''
trap '[ -z "$server" ] || kill "$server" 2> /dev/null; rm -rf "$work"' EXIT
failures=0
check() { # <name> <expected> <actual>
  if [ "$2" = "$3" ]
  then echo "ok   $1"
  else echo "FAIL $1"; echo "  expected: $2"; echo "  actual:   $3"; failures=$((failures + 1)); fi
}

# ---- fixtures: repository g/<name>/<version>/<name>-<version>.{pom,jar,aar}
repo="$work/repo"
artifact() { # <name> <extension> <folder with the content> (a missing folder: no artifact)
  mkdir -p "$repo/g/$1/1"
  [ -z "${3:-}" ] || (cd "$3" && zip -q -r "$repo/g/$1/1/$1-1.$2" .)
}
pom() { # <name> <licence name, empty for none>
  mkdir -p "$repo/g/$1/1"
  if [ -n "$2" ]
  then printf '<project>\n  <name>%s</name>\n  <licenses>\n    <license>\n      <name> %s </name>\n    </license>\n  </licenses>\n</project>\n' "$1" "$2" > "$repo/g/$1/1/$1-1.pom"
  else printf '<project><name>%s</name></project>\n' "$1" > "$repo/g/$1/1/$1-1.pom"; fi
}
bar=$(printf '=%.0s' {1..30})

mkdir -p "$work/a/META-INF"
printf 'mit a\r\n' > "$work/a/META-INF/LICENSE.txt"
artifact a jar "$work/a"; pom a MIT

mkdir -p "$work/b/inner"
printf 'dagger text' > "$work/b/third_party_licenses.txt"
printf '{"Dagger": {"start": 0, "length": 6}, "Other": {"start": 7, "length": 4}}' > "$work/b/third_party_licenses.json"
printf 'repeated\n' > "$work/b/LICENSE"
printf 'Third-party software linked into libb.so, besides the Rust standard library (MIT OR Apache-2.0).\n\n%s\ncrate 1.0 (MIT)\n%s\n\ncrate text\n\n%s\nbare 2.0 (MIT OR Apache-2.0)\n%s\n' "$bar" "$bar" "$bar" "$bar" > "$work/b/inner/THIRD-PARTY-NOTICES.txt"
(cd "$work/b/inner" && zip -q ../classes.jar THIRD-PARTY-NOTICES.txt) && rm -r "$work/b/inner"
artifact b aar "$work/b"; pom b 'The Apache Software License, Version 2.0'

mkdir -p "$work/empty"; touch "$work/empty/x.txt"
artifact b-bom jar "$work/empty"; pom b-bom Apache-2.0
artifact c jar "$work/empty"; pom c Apache-2.0
artifact c-jvm jar "$work/empty"; pom c-jvm Apache-2.0
artifact nopom jar "$work/empty"; pom nopom ''
pom pomonly MIT

printf 'apache text\n' > "$work/apache.txt"
printf 'mit text\n' > "$work/mit.txt"
cat > "$work/policy.json" <<'JSON'
{"aliases": {"The Apache Software License, Version 2.0": "Apache-2.0"},
 "declared": {"g:nopom": "BSD-3-Clause"},
 "licenceTexts": {"Apache-2.0": ["file:apache.txt"], "Rust Standard Library": ["file:apache.txt", "file:mit.txt"], "Dagger": ["play:Dagger"]}}
JSON

(cd "$repo" && python3 -u -m http.server 0 --bind 127.0.0.1 > "$work/server.log" 2>&1) &
server=$!
for _ in $(seq 50); do port=$(sed -nE 's/.*port ([0-9]+).*/\1/p' "$work/server.log"); [ -z "$port" ] || break; sleep 0.1; done
[ -n "${port:-}" ] || { echo "no server"; exit 1; }
url="http://127.0.0.1:$port"

# ---- licence_gradle_with_code
printf 'g:a:1\ng:b-bom:1\ng:c:1\ng:c-jvm:1\ng:d:1\ng:d-android:1\n' > "$work/modules.txt"
check "modules that bring code" "g:a:1 g:c-jvm:1 g:d-android:1" "$(licence_gradle_with_code "$work/modules.txt" | tr '\n' ' ' | sed 's/ $//')"

# ---- licence_gradle_pom and licence_gradle_crates
check "licences of a POM" '["MIT"]' "$(licence_gradle_pom "$repo/g/a/1/a-1.pom")"
check "no licence in a POM" '[]' "$(licence_gradle_pom "$repo/g/nopom/1/nopom-1.pom")"
printf '%s\r\nx 1 (MIT)\r\n%s\r\n\r\ntext\r\n' "$bar" "$bar" > "$work/notices.txt"
check "Rust crates of a notices file" '[{"name":"x","version":"1","licence":"MIT","text":"text"}]' "$(licence_gradle_crates "$work/notices.txt")"

# ---- licence_gradle_generate
printf 'g:a:1\ng:b:1\ng:b-bom:1\ng:c:1\ng:c-jvm:1\ng:nopom:1\ng:pomonly:1\n' > "$work/modules.txt"
licence_gradle_generate "$work/modules.txt" "$work/policy.json" "$work/out.json" Android "$url" "$work/cache"
check "components, sorted, without BOM, multiplatform root and module without artifact" 'bare crate Dagger g:a g:b g:c-jvm g:nopom Other Rust Standard Library' \
  "$(jq -r '[.[].name] | join(" ")' "$work/out.json")"
check "module with its own text" '{"name":"g:a","version":"1","licence":"MIT","ecosystem":"Android","texts":["mit a"]}' "$(jq -c '.[] | select(.name == "g:a")' "$work/out.json")"
check "alias and text by licence" '{"name":"g:b","version":"1","licence":"Apache-2.0","ecosystem":"Android","texts":["apache text"]}' "$(jq -c '.[] | select(.name == "g:b")' "$work/out.json")"
check "Google Play sections" '[{"name":"Dagger","licence":"See the text","ecosystem":"Embedded in Google Play libraries","texts":["dagger"]},{"name":"Other","licence":"See the text","ecosystem":"Embedded in Google Play libraries","texts":["text"]}]' \
  "$(jq -c '[.[] | select(.ecosystem | startswith("Embedded"))]' "$work/out.json")"
check "embedded Rust crates, the text of the licence when a crate has none" '[["bare","Rust (b)","MIT OR Apache-2.0",["apache text"]],["crate","Rust (b)","MIT",["crate text"]]]' \
  "$(jq -c '[.[] | select(.ecosystem | startswith("Rust (")) | [.name, .ecosystem, .licence, .texts]]' "$work/out.json")"
check "Rust standard library named by the header of the notices" '{"name":"Rust Standard Library","licence":"MIT OR Apache-2.0","ecosystem":"Rust standard library","source":"g:b:1","note":"Linked into libb.so.","texts":["apache text","mit text"]}' \
  "$(jq -c '.[] | select(.name == "Rust Standard Library")' "$work/out.json")"
check "header of the notices" '[{"licence":"MIT OR Apache-2.0","library":"libb.so"}]' "$(printf 'Third-party software linked into libb.so, besides the Rust standard library (MIT OR Apache-2.0).\r\nrest\n' > "$work/h.txt"; licence_gradle_std "$work/h.txt")"
check "no header" '[]' "$(licence_gradle_std "$work/notices.txt")"
check "licence declared by the policy" '"BSD-3-Clause"' "$(jq -c '.[] | select(.name == "g:nopom") | .licence' "$work/out.json")"
check "shape accepted by licenses/merge" 'true' "$(jq -c 'all(.[]; has("name") and has("licence") and has("ecosystem") and (.texts | type == "array"))' "$work/out.json")"

[ "$failures" -eq 0 ] || { echo "$failures failure(s)"; exit 1; }
echo "all tests passed"
