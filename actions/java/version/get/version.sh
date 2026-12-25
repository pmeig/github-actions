# java version helpers, only definitions: source it, nothing runs.

# reads $KEY in the .properties file $FILE (no match is not an error)
property_value() {
  tr -d '\r' < "$FILE" | awk -v key="$KEY" '
    { line = $0; sub(/^[[:space:]]+/, "", line) }
    line ~ /^[#!]/ { next }
    index(line, key) == 1 {
      rest = substr(line, length(key) + 1)
      if (rest ~ /^[[:space:]]*[=:]/) {
        sub(/^[[:space:]]*[=:][[:space:]]*/, "", rest)
        sub(/[[:space:]]+$/, "", rest)
        print rest
        exit
      }
    }' || true
}

# <value>: the value, or empty when it holds a placeholder
ignore_placeholder() {
  if [[ "$1" != *'${'* ]]; then printf '%s' "$1"; fi
}

# <name>: content of the tag <name> of the pom.xml $FILE
pom_tag() {
  tr -d '\r\n' < "$FILE" | sed -nE "s#.*<$1>[[:space:]]*([^<[:space:]]*)[[:space:]]*</$1>.*#\1#p" | head -1 || true
}

# first tag of $KEY (default the java version tags) with a value without placeholder
pom_value() {
  local name candidate
  for name in ${KEY:-java.version maven.compiler.release maven.release maven.compiler.source}
  do
    candidate=$(pom_tag "$name")
    if [ -n "$candidate" ] && [[ "$candidate" != *'${'* ]]
    then
      printf '%s' "$candidate"
      return 0
    fi
  done
}

# <candidate>...: the first one that is a version number, else empty
first_version() {
  local candidate
  for candidate in "$@"
  do
    if [[ "$candidate" =~ ^[0-9]+(\.[0-9]+)*$ ]]
    then
      printf '%s' "$candidate"
      return 0
    fi
  done
}
