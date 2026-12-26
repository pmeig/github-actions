# Functions shared by the actions licences/<language>/generate (source this file).

# <folder>: JSON array of the licence texts found under the folder (tests, examples, node_modules and target skipped), blanks cleaned
licence_texts() {
  local file
  find "$1" \( -name tests -o -name test -o -name testdata -o -name benches -o -name examples -o -name node_modules -o -name target \) -prune -o -type f -print |
    LC_ALL=C sort |
    while IFS= read -r file
    do
      basename "$file" | grep -qiE '^(licen[cs]e|copying|copyright|notice|unlicense|patents)' || continue
      basename "$file" | grep -qiE '\.(rs|py|go|js|spdx)$' && continue
      jq -Rs 'sub("^\uFEFF"; "") | gsub("\r\n?"; "\n") | gsub("[ \t]+(?=\n)"; "") | sub("^\n+"; "") | sub("\\s+$"; "")' "$file"
    done | jq -s '.'
}

# <folder>: adds the field `texts` (licence texts of the folder) to the component read on the standard input
licence_component() {
  local dir=$1
  jq -c --argjson texts "$(licence_texts "$dir")" '. + {texts: $texts}'
}
