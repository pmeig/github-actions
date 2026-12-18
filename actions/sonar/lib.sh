#!/usr/bin/env bash
# Shared by the sonar setup actions: writes the fragment of ONE module.
# A fragment is a folder `<output>/<name>/`: fragment.properties (paths relative to the repository root,
# `@fragment@` for the files it carries) plus copies of the coverage reports (and compiled classes).
# It is read by actions/sonar/scan. Run from the repository root (GITHUB_WORKSPACE).

fail() { echo "::error title=sonar::$*" >&2; exit 1; }

# one item per line from a comma or newline separated list, trimmed
items() { printf '%s\n' "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; /^$/d; /^\.\/$/d'; }

# <workspace> <kind> <name> <output>: sets MODULE (path from the root, '' for the root), NAME, FRAGMENT
fragment_init() {
  [ -d "$1" ] || fail "workspace not found: $1"
  MODULE=$(realpath --relative-to=. "$1")
  [[ "$MODULE" != ..* ]] || fail "workspace outside the repository: $1"
  [ "$MODULE" != . ] || MODULE=''
  NAME=${3:-$2-${MODULE:-root}}
  NAME=${NAME//[^A-Za-z0-9._-]/-}
  [[ "$NAME" != .* ]] || fail "invalid fragment name: $NAME"
  FRAGMENT="${4:-sonar-fragments}/$NAME"
  rm -rf "$FRAGMENT"
  mkdir -p "$FRAGMENT/reports"
  declare -gA VALUES=()
  KEYS=()
  COPIES=0
}

# a path or pattern of the module, seen from the repository root
pre() {
  local p=${1#./}
  if [ -z "$MODULE" ]; then echo "$p"; elif [ "$p" = . ]; then echo "$MODULE"; else echo "$MODULE/$p"; fi
}

# <key> <value>: appends to the list of the key, without duplicate
add() {
  if [ -z "${VALUES[$1]+x}" ]; then KEYS+=("$1"); VALUES[$1]=$2
  elif [[ ",${VALUES[$1]}," != *",$2,"* ]]; then VALUES[$1]+=",$2"
  fi
}

# <key> <list>: every item prefixed by the module
add_prefixed() {
  local item
  while IFS= read -r item; do [ -z "$item" ] || add "$1" "$(pre "$item")"; done < <(items "$2")
}

# <file or folder> <folder of the fragment>: copies it in the fragment, sets COPY to its value in the properties
carry() {
  COPIES=$((COPIES + 1))
  local target="$2/$COPIES-$(basename "$1")"
  mkdir -p "$FRAGMENT/$2"
  cp -R "$1" "$FRAGMENT/$target"
  COPY="@fragment@/$target"
}

# <key> <lcov report>: copy whose SF paths are relative to the repository root (the runner that built the report
# wrote absolute paths, or paths relative to the module)
carry_lcov() {
  COPIES=$((COPIES + 1))
  local target="reports/$COPIES-$(basename "$2")" root repository=${GITHUB_REPOSITORY:-}
  root=$(pwd -P)
  repository=${repository#*/}
  tr -d '\r' < "$2" | ROOT="$root" WS="${GITHUB_WORKSPACE:-$root}" REPO="$repository" MOD="$MODULE" awk '
    function exists(f,   line, r) { r = (getline line < f); if (r >= 0) close(f); return r >= 0 }
    function strip(p, base) { gsub(/\\/, "/", base); if (base != "" && index(p, base "/") == 1) return substr(p, length(base) + 2); return p }
    /^SF:/ {
      p = substr($0, 4); gsub(/\\/, "/", p); mod = ENVIRON["MOD"]; repo = ENVIRON["REPO"]
      p = strip(strip(p, ENVIRON["WS"]), ENVIRON["ROOT"])
      if (p ~ /^(\/|[A-Za-z]:\/)/) {
        twice = "/" repo "/" repo "/"
        if (repo != "" && index(p, twice)) p = substr(p, index(p, twice) + length(twice))
        else if (mod != "" && match(p, ".*/" mod "/")) p = mod "/" substr(p, RLENGTH + 1)
      } else {
        sub(/^\.\//, "", p)
        if (mod != "" && index(p, mod "/") != 1) p = mod "/" p
        else if (mod != "" && !exists(p) && exists(mod "/" p)) p = mod "/" p
      }
      print "SF:" p; next
    }
    { print }' > "$FRAGMENT/$target"
  add "$1" "@fragment@/$target"
}

fragment_write() {
  local key
  {
    echo "# sonar fragment name=$NAME"
    for key in "${KEYS[@]}"; do echo "$key=${VALUES[$key]}"; done
  } > "$FRAGMENT/fragment.properties"
  cat "$FRAGMENT/fragment.properties"
  # the coverage reports of the fragment, repository-relative, as a comma list
  local coverage='' reports
  for key in "${KEYS[@]}"
  do
    [[ "$key" == *[rR]eportPaths ]] || continue
    reports=${VALUES[$key]//@fragment@/$FRAGMENT}
    coverage=${coverage:+$coverage,}$reports
  done
  if [ -n "${GITHUB_OUTPUT:-}" ]
  then
    { echo "fragment=$FRAGMENT"; echo "name=$NAME"; echo "coverage=$coverage"; } >> "$GITHUB_OUTPUT"
  fi
}
