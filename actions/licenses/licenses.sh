# Functions shared by the actions licenses/<language>/generate (source this file).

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
