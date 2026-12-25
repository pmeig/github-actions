# sonar properties merge, only definitions: source it, nothing runs.

# <properties> <merged> <fragments folder>: prints the properties file completed with the fragment lines of <merged>.
# Lists are merged, a value already written is never replaced. Only the keys below are read from a fragment: a fragment
# comes from an artifact or a cache and must not be able to set the host or the token.
merge_properties() {
  local properties=$1 merged=$2 fragments=$3
  local lists=' sonar.sources sonar.tests sonar.test.inclusions sonar.exclusions sonar.coverage.exclusions sonar.cpd.exclusions sonar.java.binaries sonar.java.test.binaries sonar.java.libraries sonar.coverage.jacoco.xmlReportPaths sonar.javascript.lcov.reportPaths sonar.rust.lcov.reportPaths sonar.rust.cargo.manifestPaths sonar.typescript.tsconfigPaths '
  local scalars=' sonar.rust.clippy.enabled '
  local base
  base=$(realpath "$(dirname "$properties")")
  awk -v lists="$lists" -v scalars="$scalars" -v excluded="$(realpath -m --relative-to="$base" "$fragments")" '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    function append(key, csv,   n, i, part, item) {
      n = split(csv, part, ",")
      for (i = 1; i <= n; i++) {
        item = trim(part[i])
        if (item != "" && !((key, item) in seen)) { seen[key, item] = 1; value[key] = value[key] == "" ? item : value[key] "," item }
      }
    }
    function keyof(line) { return index(line, "=") ? trim(substr(line, 1, index(line, "=") - 1)) : "" }
    function outermost(key,   n, i, j, part, kept, inside) {
      n = split(value[key], part, ",")
      for (i = 1; i <= n; i++) {
        inside = 0
        for (j = 1; j <= n; j++) if (i != j && index(part[i], part[j] "/") == 1) inside = 1
        if (!inside) kept = kept == "" ? part[i] : kept "," part[i]
      }
      if (n) value[key] = kept
    }
    { sub(/\r$/, "") }
    # the properties file: continuation lines are joined
    FNR == NR {
      line = pending == "" ? $0 : pending trim($0)
      if (line ~ /\\$/ && line !~ /^[ \t]*[#!]/) { pending = substr(line, 1, length(line) - 1); next }
      pending = ""; text[++count] = line
      if (line !~ /^[ \t]*[#!]/ && (key = keyof(line)) != "") {
        present[key] = 1
        if (index(lists, " " key " ")) { at[key] = count; append(key, substr(line, index(line, "=") + 1)) }
      }
      next
    }
    # the fragments
    {
      key = keyof($0); rest = substr($0, index($0, "=") + 1)
      if (index(lists, " " key " ")) {
        if (!(key in added)) { added[key] = 1; order[++extra] = key }
        pendingItems[key] = pendingItems[key] "," rest
      } else if (index(scalars, " " key " ") && !(key in present)) { present[key] = 1; tail[++tails] = $0 }
    }
    END {
      # inclusions restrict every test folder: the ones written without any must stay whole
      if (("sonar.test.inclusions" in added) && value["sonar.test.inclusions"] == "" && value["sonar.tests"] != "") {
        n = split(value["sonar.tests"], part, ",")
        for (i = 1; i <= n; i++) append("sonar.test.inclusions", part[i] "/**")
      }
      for (i = 1; i <= extra; i++) append(order[i], pendingItems[order[i]])
      if (value["sonar.sources"] == ".") append("sonar.exclusions", excluded "/**")
      # a folder inside another one of the same list would be indexed twice
      outermost("sonar.sources"); outermost("sonar.tests")
      for (i = 1; i <= count; i++) {
        key = text[i] ~ /^[ \t]*[#!]/ ? "" : keyof(text[i])
        if (key in at) { if (at[key] == i) print key "=" value[key] } else print text[i]
      }
      for (i = 1; i <= extra; i++) if (!(order[i] in at) && value[order[i]] != "") print order[i] "=" value[order[i]]
      for (i = 1; i <= tails; i++) print tail[i]
    }' "$properties" "$merged"
}
