# Shell functions of the sonar actions, only definitions: source it, nothing runs.

source "$(dirname "${BASH_SOURCE[0]}")/../../shell/github/github.sh"

sonar_fail() { echo "::error title=sonar::$*" >&2; exit 1; }

# <op> <key> <value>: appends the one-word entry `op:key:value` (op list|value|copy|lcov) to the variable entries, read by sonar/fragment;
# the value may hold `:`, `=` and whitespace (encoded with gh_safe_space '~', restored by sonar/fragment), not `~`
to_entries() {
  entries+=" $(gh_safe_space '~' "$1:$2:$3")"
}

# one item per line from a comma or newline separated list, trimmed
items() { printf '%s\n' "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; /^$/d; /^\.\/$/d'; }

# sets MODULE (path from the root, '' for the root), NAME, FRAGMENT
fragment_init() {
  [ -d "$1" ] || sonar_fail "workspace not found: $1"
  MODULE=$(realpath --relative-to=. "$1")
  [[ "$MODULE" != ..* ]] || sonar_fail "workspace outside the repository: $1"
  [ "$MODULE" != . ] || MODULE=''
  NAME=${3:-$2-${MODULE:-root}}
  NAME=${NAME//[^A-Za-z0-9._-]/-}
  [[ "$NAME" != .* ]] || sonar_fail "invalid fragment name: $NAME"
  FRAGMENT="${4:-sonar-fragments}/$NAME"
  rm -rf "$FRAGMENT"
  mkdir -p "$FRAGMENT/reports"
  declare -gA VALUES=()
  KEYS=()
  COPIES=0
}

# a path or pattern of the module, seen from the repository root (needs MODULE)
pre() {
  local p=${1#./}
  if [ -z "$MODULE" ]; then echo "$p"; elif [ "$p" = . ]; then echo "$MODULE"; else echo "$MODULE/$p"; fi
}

# <key> <value>: appends to the list of the key, without duplicate (needs fragment_init)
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

# <key> <file or folder>: copies it in the fragment
carry() {
  COPIES=$((COPIES + 1))
  local source target folder=reports
  source=$(pre "$2")
  [ -d "$source" ] && folder=binaries
  target="$folder/$COPIES-$(basename "$source")"
  mkdir -p "$FRAGMENT/$folder"
  cp -R "$source" "$FRAGMENT/$target"
  add "$1" "@fragment@/$target"
}

# <key> <lcov report>: copy whose SF paths are relative to the repository root (the runner that built the report
# wrote absolute paths, or paths relative to the module)
carry_lcov() {
  COPIES=$((COPIES + 1))
  local source target root repository=${GITHUB_REPOSITORY:-}
  source=$(pre "$2")
  target="reports/$COPIES-$(basename "$source")"
  root=$(pwd -P)
  repository=${repository#*/}
  tr -d '\r' < "$source" | ROOT="$root" WS="${GITHUB_WORKSPACE:-$root}" REPO="$repository" MOD="$MODULE" awk '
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

# writes fragment.properties and the outputs fragment, name, coverage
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
  { echo "fragment=$FRAGMENT"; echo "name=$NAME"; echo "coverage=$coverage"; } >> "$GITHUB_OUTPUT"
}

# newest artifact <base>-<hash> of another successful run of this workflow (never of a fork), as "<run> <name>"
# (env BASE the artifact name without hash, BRANCH the head branch or empty, gh authenticated)
find_artifact() {
  local page out run name
  local workflow
  workflow=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" --jq .workflow_id | tr -d '\r')
  for page in $(seq 1 10)
  do
    out=$(gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?per_page=100&page=$page" --jq '(.artifacts | length),
      (.artifacts | sort_by(.created_at) | reverse | .[]
        | select((.expired | not) and (.name | startswith(env.BASE + "-")) and (env.BRANCH == "" or .workflow_run.head_branch == env.BRANCH)
            and .workflow_run.head_repository_id == .workflow_run.repository_id)
        | [.workflow_run.id, .name] | @tsv)' | tr -d '\r')
    while IFS=$'\t' read -r run name
    do
      [ -n "$run" ] && [ "$run" != "$GITHUB_RUN_ID" ] || continue
      if [ "$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run" --jq '[.conclusion, .workflow_id] | @tsv' | tr -d '\r')" = "success	$workflow" ]
      then
        printf '%s %s\n' "$run" "$name"
        return 0
      fi
    done < <(tail -n +2 <<< "$out")
    [ "$(head -n 1 <<< "$out")" -ge 100 ] || return 0
  done
}
