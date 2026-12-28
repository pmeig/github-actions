# Functions of the action licenses/gradle/generate (source ../licenses.sh first, then this file).

# <group:name:version> <extension> <cache folder> <repositories, space separated>: path of the file of a Maven module, downloaded once
# (a `.404` marker remembers a file no repository has, nothing is printed then)
licence_gradle_file() {
  local group name version file repository url code
  IFS=: read -r group name version <<< "$1"
  file="$3/${group}~${name}~${version}.$2"
  [ ! -f "$file.404" ] || return 0
  mkdir -p "$3"
  if [ ! -f "$file" ]
  then
    for repository in $4
    do
      url="${repository%/}/${group//.//}/$name/$version/$name-$version.$2"
      code=$(curl -sSL --retry 5 --retry-delay 30 -o "$file.part" -w '%{http_code}' "$url") || { rm -f "$file.part"; return 1; }
      if [ "$code" = 200 ]
      then
        mv "$file.part" "$file"
        break
      fi
      rm -f "$file.part"
      [ "$code" = 404 ] || { gh_error "$url: HTTP $code"; return 1; }
    done
    [ -f "$file" ] || { : > "$file.404"; return 0; }
  fi
  echo "$file"
}

# <modules file>: the modules that bring code, one per line: no BOM, no multiplatform root whose -android or -jvm twin is listed
licence_gradle_with_code() {
  jq -R -r -s '
    split("\n") | map(select(length > 0)) as $all
    | $all[] | . as $m | ($m | split(":")) as [$g, $n, $v]
    | select(($n | endswith("-bom") | not) and (($all | index([$g + ":" + $n + "-android:" + $v])) | not) and (($all | index([$g + ":" + $n + "-jvm:" + $v])) | not))' "$1"
}

# <archive> <folder>: unpacks a jar or an aar, and the jars found inside, at any depth, in a folder `<jar>.d` next to each
licence_gradle_unpack() {
  local jar
  mkdir -p "$2"
  unzip -qq -o "$1" -d "$2" || return 1
  while true
  do
    jar=$(find "$2" -name '*.jar' -print -quit)
    [ -n "$jar" ] || break
    mkdir -p "$jar.d"
    unzip -qq -o "$jar" -d "$jar.d" 2> /dev/null || true
    mv "$jar" "$jar.unpacked"
  done
}

# <pom>: JSON array of the licence names declared by a POM
licence_gradle_pom() {
  tr '\n' ' ' < "$1" | sed -E 's#</license>#&\n#g' |
    sed -nE 's#.*<license>.*<name>[[:space:]]*(.*[^[:space:]])[[:space:]]*</name>.*#\1#p' |
    jq -R -s -c 'split("\n") | map(select(length > 0))'
}

# <notices file>: JSON array of the blocks `name version (licence)` between lines of `=` (THIRD-PARTY-NOTICES.txt of the Rust crates a library embeds)
licence_gradle_crates() {
  jq -R -s -c '
    def clean: sub("^\uFEFF"; "") | gsub("\r\n?"; "\n") | gsub("[ \t]+(?=\n)"; "") | sub("^\n+"; "") | sub("\\s+$"; "");
    gsub("\r\n"; "\n") as $t
    | [$t | match("(?m)^={20,}\n(.+) (\\S+) \\((.+)\\)\n={20,}$"; "g")] as $heads
    | [range(0; $heads | length) as $i
       | $heads[$i] as $h
       | ($t[($h.offset + $h.length):(if $i + 1 < ($heads | length) then $heads[$i + 1].offset else ($t | length) end)] | clean) as $text
       | {name: $h.captures[0].string, version: $h.captures[1].string, licence: $h.captures[2].string, text: $text}]' "$1"
}

# <notices file>: JSON array [{licence, library}] when the header says `... linked into <library>.so, besides the Rust standard library (<licence>).`, else []
licence_gradle_std() {
  jq -R -s -c '
    sub("^\uFEFF"; "") | gsub("\r\n?"; "\n")
    | [match("(?m)^.*besides the Rust standard library \\(([^)\n]+)\\).*$").string
       | {licence: capture("besides the Rust standard library \\((?<l>[^)]+)\\)").l, library: (capture("linked into (?<lib>\\S+\\.so)") .lib? // null)}]' "$1"
}

# <archive> <module> <folder>: reads what an artifact says about its licences, adds to <folder>/sections.ndjson ({name, text}: the
# Google Play third_party_licenses it embeds) and <folder>/crates.ndjson ({name, version, licence, text, source}: embedded Rust crates, the
# module is the source) and <folder>/std.ndjson ({licence, library, source}: the Rust standard library, named by the header of the notices), and prints the JSON array of its own licence texts (none when it carries the Google Play sections, they repeat them)
licence_gradle_read() {
  local archive=$1 module=$2 folder=$3 unpacked index text name start length
  unpacked=$(mktemp -d "$folder/unpacked.XXXXXX")
  licence_gradle_unpack "$archive" "$unpacked" || gh_fail "$module: not a zip file"
  while IFS= read -r index
  do
    text="$(dirname "$index")/third_party_licenses.txt"
    [ -f "$text" ] || continue
    while IFS=$'\t' read -r name start length
    do
      tail -c "+$((start + 1))" "$text" | head -c "$length" |
        jq -R -s -c --arg name "$name" 'sub("^\uFEFF"; "") | gsub("\r\n?"; "\n") | gsub("[ \t]+(?=\n)"; "") | sub("^\n+"; "") | sub("\\s+$"; "") | {name: $name, text: .}' >> "$folder/sections.ndjson"
    done < <(jq -r 'to_entries[] | [.key, .value.start, .value.length] | @tsv' "$index")
  done < <(find "$unpacked" -name third_party_licenses.json | LC_ALL=C sort)
  while IFS= read -r index
  do
    licence_gradle_crates "$index" | jq -c --arg source "$module" '.[] | . + {source: $source}' >> "$folder/crates.ndjson"
    licence_gradle_std "$index" | jq -c --arg source "$module" '.[] | . + {source: $source}' >> "$folder/std.ndjson"
  done < <(find "$unpacked" -name 'THIRD-PARTY-NOTICES.txt' | LC_ALL=C sort)
  if [ -n "$(find "$unpacked" -name third_party_licenses.json -print -quit)" ]
  then
    echo '[]'
  else
    licence_texts "$unpacked"
  fi
  rm -rf "$unpacked"
}

# jq program that assembles the components. Input: the components read (name, version, licence, labels, texts). Arguments: $sections,
# $crates and $std (slurped), $policy (slurped), $files (slurped: the content of the `file:` references of `licenceTexts`, by reference), $ecosystem.
# Output: the JSON array of the components, the Google Play sections and the embedded Rust crates included
GRADLE_JQ='
  def clean: sub("^\uFEFF"; "") | gsub("\r\n?"; "\n") | gsub("[ \t]+(?=\n)"; "") | sub("^\n+"; "") | sub("\\s+$"; "");
  def distinct: reduce .[] as $i ([]; if index([$i]) then . else . + [$i] end);
  ($policy[0].licenceTexts // {}) as $given
  | def resolve($ref):
      ($ref | capture("^(?<kind>[a-z]+):(?<value>.*)$")) as $r
      | if $r.kind == "file" then [$files[0][$r.value] | clean]
        elif $r.kind == "play" then ([$sections[0][] | select(.name == $r.value) | .text] | if length == 0 then error("\($ref): no such section in the artifacts") else . end)
        else error("\($ref): unknown reference") end;
    def fallback($labels):
      ([$labels[] | select($given[.])] | first) as $label
      | if $label then [$given[$label][] | resolve(.)] | add else [] end;
    def licence_of:
      .[:600] as $head
      | if ($head | test("Apache License,?\\s+Version 2\\.0")) then "Apache-2.0"
        elif ($head | test("^The MIT License")) then "MIT"
        elif ($head | test("Play Core Software Development Kit Terms")) then "Play Core Software Development Kit Terms of Service"
        elif ($head | test("ANDROID SOFTWARE DEVELOPMENT KIT")) then "Android Software Development Kit License"
        else "See the text" end;
  ( map({name, version, licence, ecosystem: $ecosystem, texts: (if (.texts | length) > 0 then .texts else fallback(.labels) end)}) ) as $modules
  | ( $sections[0] | group_by(.name) | map({name: .[0].name, texts: (map(.text) | distinct)})
      | map({name, licence: (.texts[0] | licence_of | ($policy[0].aliases[.] // .)), ecosystem: "Embedded in Google Play libraries", texts}) ) as $embedded
  | ( $crates[0] | map(. as $c
        | ($c.source | split(":")[1]) as $from
        | {name: $c.name, version: $c.version, licence: $c.licence, ecosystem: "Rust (\($from))",
           texts: (if $c.text != "" then [$c.text] else fallback([$c.licence | match("[A-Za-z0-9.+-]+"; "g").string] - ["OR", "AND", "WITH"]) end)}) ) as $rust
  | ( $std[0] | unique_by(.licence) | map(
        . as $s
        | {name: "Rust Standard Library", licence: $s.licence, ecosystem: "Rust standard library", source: $s.source}
          + (if $s.library then {note: "Linked into \($s.library)."} else {} end)
          + {texts: (if $given["Rust Standard Library"] then [$given["Rust Standard Library"][] | resolve(.)] | add
                     else fallback([$s.licence | match("[A-Za-z0-9.+-]+"; "g").string] - ["OR", "AND", "WITH"]) end)}) ) as $standard
  | ($modules + $embedded + $rust + $standard) | sort_by([(.name | ascii_downcase), (.version // "")])
'

# <modules file> <policy file> <output> <ecosystem> <repositories> <cache folder>: writes the JSON array of the components of the modules listed in
# the file (group:name:version, one per line); see the action for the policy
licence_gradle_generate() {
  local modules_file=$1 policy=$2 output=$3 ecosystem=$4 repositories=$5 cache=$6 work module group name version pom archive extension extensions texts folder reference
  work=$(mktemp -d)
  : > "$work/components.ndjson"
  : > "$work/sections.ndjson"
  : > "$work/crates.ndjson"
  : > "$work/std.ndjson"
  while IFS= read -r module
  do
    module=${module%$'\r'}
    IFS=: read -r group name version <<< "$module"
    pom=$(licence_gradle_file "$module" pom "$cache" "$repositories") || gh_fail "$module: POM not downloaded"
    [ -n "$pom" ] || gh_fail "$module: no POM in $repositories"
    extensions=(jar aar)
    [[ "$group" != androidx.* && "$group" != com.google.android* ]] || extensions=(aar jar)
    archive=''
    for extension in "${extensions[@]}"
    do
      archive=$(licence_gradle_file "$module" "$extension" "$cache" "$repositories") || gh_fail "$module: $extension not downloaded"
      [ -z "$archive" ] || break
    done
    if [ -z "$archive" ]
    then
      gh_info "$module: no jar or aar, left out"
      continue
    fi
    texts=$(licence_gradle_read "$archive" "$module" "$work")
    licence_gradle_pom "$pom" |
      jq -c --arg name "$group:$name" --arg version "$version" --argjson texts "$texts" --slurpfile policy "$policy" '
        (map($policy[0].aliases[.] // .) | reduce .[] as $l ([]; if index([$l]) then . else . + [$l] end)) as $found
        | ((if ($found | length) > 0 then $found else [$policy[0].declared[$name] // empty] end)) as $labels
        | {name: $name, version: $version, licence: ($labels | if length > 0 then join(" AND ") else null end), labels: $labels, texts: $texts}' >> "$work/components.ndjson"
  done < <(licence_gradle_with_code "$modules_file")
  echo '{}' > "$work/files.json"
  folder=$(dirname "$policy")
  for reference in $(jq -r '[(.licenceTexts // {})[][] | select(startswith("file:")) | .[5:]] | unique[]' "$policy" | tr -d '\r')
  do
    [ -f "$folder/$reference" ] || gh_fail "text not found: $reference (next to $policy)"
    jq --arg name "$reference" --rawfile text "$folder/$reference" '. + {($name): $text}' "$work/files.json" > "$work/files.next" && mv "$work/files.next" "$work/files.json"
  done
  jq -s -c --slurpfile sections <(jq -s '.' "$work/sections.ndjson") --slurpfile crates <(jq -s '.' "$work/crates.ndjson") --slurpfile std <(jq -s '.' "$work/std.ndjson") \
    --slurpfile policy "$policy" --slurpfile files "$work/files.json" --arg ecosystem "$ecosystem" "$GRADLE_JQ" "$work/components.ndjson" > "$output.tmp" ||
    gh_fail "components not assembled"
  mv "$output.tmp" "$output"
  rm -rf "$work"
}
