# Functions shared by the actions licenses/<language>/generate (source this file).

# <folder>: JSON array of the licence texts found under the folder (tests, examples, node_modules and target skipped), blanks cleaned
licence_texts() {
  local file
  find "$1" \( -name tests -o -name test -o -name testdata -o -name benches -o -name examples -o -name node_modules -o -name target \) -prune -o -type f -print |
    LC_ALL=C sort |
    while IFS= read -r file
    do
      basename "$file" | grep -qiE '^(licen[cs]e|copying|copyright|notice|unlicense|patents)' || continue
      basename "$file" | grep -qiE '\.(rs|py|go|js|spdx|class)$' && continue
      jq -Rs 'sub("^\uFEFF"; "") | gsub("\r\n?"; "\n") | gsub("[ \t]+(?=\n)"; "") | sub("^\n+"; "") | sub("\\s+$"; "")' "$file"
    done | jq -s '.'
}

# <folder>: adds the field `texts` (licence texts of the folder) to the component read on the standard input
licence_component() {
  local dir=$1
  jq -c --argjson texts "$(licence_texts "$dir")" '. + {texts: $texts}'
}

# SPDX expression of a licence field (jq function): the old `A/B` of Cargo becomes `A OR B`, the operators are upper case,
# the legacy npm forms ({type}, [{type}]) are read, null stays null
SPDX_JQ='
  def spdx:
    (if type == "array" then map(if type == "object" then .type else . end) | join(" OR ")
     elif type == "object" then .type
     else . end) as $text
    | if $text == null or $text == "" then null
      elif ($text | test("^[A-Za-z0-9.+() /-]+$")) then
        $text | gsub("\\s*/\\s*"; " OR ") | gsub("\\s+"; " ") | gsub("(?<=\\s)(?<op>or|and|with)(?=\\s)"; "\(.op | ascii_upcase)") | sub("^\\s+|\\s+$"; "")
      else $text end;
'

# <SPDX expression> <accepted identifiers, space separated>: succeeds when the expression is satisfied
# (AND before OR, `WITH exception` only adds permissions, the old `A/B` is `A OR B`); a malformed expression is not accepted
licence_accepted() {
  local expression=$1 accepted=" $2 " expr='' skip=false word
  [[ "$expression" =~ ^[A-Za-z0-9.+()\ /-]+$ ]] || return 1
  for word in $(sed -E 's#/# OR #g; s/([()])/ \1 /g' <<< "$expression")
  do
    if [ "$skip" = true ]
    then
      skip=false
      continue
    fi
    case "$word" in
      AND) expr="$expr &&" ;;
      OR) expr="$expr ||" ;;
      WITH) skip=true ;;
      '(' | ')') expr="$expr $word" ;;
      *) if [[ "$accepted" == *" $word "* ]]; then expr="$expr 1"; else expr="$expr 0"; fi ;;
    esac
  done
  [ -n "$expr" ] && ( [ "$(( $expr ))" = 1 ] ) 2> /dev/null
}

# <file> <ecosystem>: JSON array of components read from a file of the actions generate (array, texts inline) or from an already merged
# one ({components, texts}, texts by index, expanded here); the ecosystem fills the components that have none
licence_load() {
  jq -c --arg ecosystem "$2" '
    (if type == "object" then . as $d | .components | map(.texts |= map($d.texts[.])) else . end)
    | map(. + {ecosystem: (.ecosystem // $ecosystem)})' "$1"
}

# jq program of licenses/merge. Input: the components. Arguments: $policy and $files (slurped, so in an array): the policy file, and the content of
# the text files `file:` of the policy by name. Output: {components, texts}, each text written once, the components pointing at it by index
MERGE_JQ='
  def clean: sub("^\uFEFF"; "") | gsub("\r\n?"; "\n") | gsub("[ \t]+(?=\n)"; "") | sub("^\n+"; "") | sub("\\s+$"; "");
  def distinct: reduce .[] as $i ([]; if index([$i]) then . else . + [$i] end);
  . as $all
  | ($policy[0].texts // {}) as $given
  | ($policy[0].notes // {}) as $notes
  | def resolve($ref):
      ($ref | capture("^(?<kind>[a-z]+):(?<value>.*)$")) as $r
      | if $r.kind == "file" then [$files[0][$r.value] | clean]
        elif $r.kind == "crate" then ([$all[] | select(.name == $r.value) | .texts] | first // error("\($ref): not in the components"))
        else error("\($ref): unknown reference") end;
    def texts($refs): [$refs[] | resolve(.)] | add // [];
  ( $all | map(. as $c | . + {texts: (if $given[.name] then texts($given[.name]) else .texts end), note: $notes[.name]}) ) as $listed
  | ( ($policy[0].extras // []) | map(. as $e |
        if $e.from and ($all | map(.name) | index([$e.from]) | not) then error("\($e.name): \($e.from) is not in the components any more")
        else {name, licence, note, ecosystem: "Other", texts: texts(.texts)} end) ) as $extras
  | ($listed + $extras | sort_by([(.name | ascii_downcase), (.version // "")]))
  | reduce .[] as $c ({components: [], texts: [], index: {}};
      reduce $c.texts[] as $t (. + {ids: []};
        ($t | gsub("\\s+"; " ")) as $key
        | if .index[$key] == null then .index[$key] = (.texts | length) | .texts += [$t] else . end
        | .ids += [.index[$key]])
      | .components += [($c + {texts: (.ids | distinct)}) | with_entries(select(.value != null and .value != ""))]
      | del(.ids))
  | {components, texts}
'

# jq program (jq -r) of the plain text of a merged file; $product names the product
RENDER_JQ='
  "\($product) - third-party notices", "",
  "\($product) contains the third-party software listed below. Each component keeps its own licence;",
  "the numbers point to the licence texts and copyright notices at the end of this file.",
  "Where a component offers a choice of licences, \($product) may use any of them.", "",
  (.components[] |
    "\([.name, .version] | map(select(. != null)) | join(" ")) - \(.licence) (\(.ecosystem))",
    (if .authors then "  Authors: \(.authors)" else empty end),
    (if .note then "  \(.note)" else empty end),
    (if (.texts | length) > 0 then "  Texts: \(.texts | map("[\(. + 1)]") | join(" "))" else empty end)),
  (.texts | to_entries[] | "", ("=" * 78), "[\(.key + 1)]", ("=" * 78), .value)
'

# <target triple>: JSON array of the "<name> <version>" of the crates the Rust standard library links for the target, read from the dependency
# tree of the library sources of the toolchain (rust-src component, added when missing; the library needs unstable cargo features, hence
# RUSTC_BOOTSTRAP) with the backtrace and panic-unwind features that every binary uses
licence_std_crates() {
  local library
  library="$(rustc --print sysroot)/lib/rustlib/src/rust/library"
  [ -f "$library/Cargo.toml" ] || rustup component add rust-src > /dev/null || return 1
  RUSTC_BOOTSTRAP=1 cargo tree --locked --manifest-path "$library/Cargo.toml" -p std --features backtrace,panic-unwind --target "$1" \
    -e normal --prefix none -f '{p}' | awk '{ sub(/^v/, "", $2); print $1 " " $2 }' | sort -u | jq -R -s -c 'split("\n") | map(select(length > 0))'
}

# <COPYRIGHT-library.html of a toolchain> <JSON array of the "<name> <version>" to keep> <ecosystem>: JSON array of the components of the Rust
# standard library (name, version, licence, authors, ecosystem, texts) among the crates linked
licence_std() {
  jq -Rs -c --argjson linked "$2" --arg ecosystem "$3" "$SPDX_JQ"'
    def decode: gsub("&#(?<n>[0-9]+);"; [.n | tonumber] | implode) | gsub("&lt;"; "<") | gsub("&gt;"; ">") | gsub("&quot;"; "\"") | gsub("&amp;"; "&");
    def clean: sub("^\uFEFF"; "") | gsub("\r\n?"; "\n") | gsub("[ \t]+(?=\n)"; "") | sub("^\n+"; "") | sub("\\s+$"; "");
    def field($block; $label): ($block | capture("<b>\($label):</b>\\s*(?<value>[^<]*)") | .value | decode | sub("^\\s+|\\s+$"; "")) // "";
    split("<h3>📦 ")[1:]
    | map(. as $block
        | ($block | capture("^(?<name>.*?)-(?<version>[0-9][^<]*)</h3>")) as $id
        | {name: $id.name, version: $id.version,
           licence: (field($block; "License") | spdx),
           authors: (field($block; "Authors") | split(", ") | map(sub("\\s*<[^>]*>"; "") | sub("^\\s+|\\s+$"; "")) | map(select(length > 0)) | join(", ") | if . == "" then null else . end),
           ecosystem: $ecosystem,
           texts: [$block | scan("<pre>([\\s\\S]*?)</pre>") | .[0] | decode | clean]})
    | map(select(("\(.name) \(.version)" as $key | $linked | index([$key])) or ("\(.name) 0.0.0" as $key | $linked | index([$key]))))' "$1"
}
