# GitHub Actions workflow commands as shell functions, only definitions: source it, nothing runs.
#
# Lists: an item that may hold whitespace is encoded with `gh_safe_space '~'` by the producer (gh_list does it for each line)
# and decoded with `gh_restore_space '~'` by the consumer, right after `for item in $VAR`. The one delimiter is `~`,
# it must not appear in the data.

# <key> <value>: step output (multi-line values are flattened with gh_list)
gh_output() { _github_file "$GITHUB_OUTPUT" "$1" "$2"; }

# <key> <value>: environment variable for the next steps of the job (multi-line values are flattened with gh_list)
gh_set_env() { _github_file "$GITHUB_ENV" "$1" "$2"; }

# <key> <value>: state shared with the post step of the action
gh_state() { _github_file "$GITHUB_STATE" "$1" "$2"; }

# <path>: prepends a directory to the PATH of the next steps
gh_add_path() { echo "$1" >> "$GITHUB_PATH"; }

# <markdown>: appends to the job summary
gh_summary() { echo "$*" >> "$GITHUB_STEP_SUMMARY"; }

# <value>: hides the value in the logs from now on
gh_mask() { echo "::add-mask::$1"; }

gh_debug() { echo "::debug::$*"; }
gh_notice() { echo "::notice::$(_github_escape "$*")"; }
gh_warn() { echo "::warning::$(_github_escape "$*")"; }
gh_error() { echo "::error::$(_github_escape "$*")"; }
gh_success() { echo "✅ $*"; }
gh_info() { echo "ℹ️ $*"; }

# <message> <title> <file> <line>: annotations on a file, title, file and line are optional ('')
gh_notice_at() { _github_annotation notice "$@"; }
gh_warn_at() { _github_annotation warning "$@"; }
gh_error_at() { _github_annotation error "$@"; }

# <message>: error annotation then stops the step
gh_fail() { gh_error "$*"; exit 1; }

# <title>: collapsible log group, close it with gh_endgroup
gh_group() { echo "::group::$*"; }
gh_endgroup() { echo "::endgroup::"; }

# <token>: no workflow command is interpreted between gh_stop_commands and gh_resume_commands
gh_stop_commands() { echo "::stop-commands::$1"; }
gh_resume_commands() { echo "::$1::"; }

# <multi-line value>: prints it on ONE line, each non-empty line (an item) separated by a space, read back with `for item in $VAR`
# (VAR passed through env, `set -f` before the loop when an item may hold glob characters). Whitespace inside a line is encoded
# with gh_safe_space '~' (the item stays one word): the consumer restores it with `item=$(gh_restore_space '~' "$item")`.
gh_list() {
  local line out=''
  while IFS= read -r line || [ -n "$line" ]
  do
    line=${line%$'\r'}
    [[ "$line" =~ [^[:space:]] ]] || continue
    line=$(gh_safe_space '~' "$line")
    out+="${out:+ }$line"
  done <<< "$1"
  echo "$out"
}

# <delimiter> <value>: prints the value with every space, tab or newline replaced by the delimiter, so it stays one word in a list (gh_list); the delimiter must not appear in the value
gh_safe_space() {
  local out=$2
  out=${out//[[:space:]]/$1}
  echo "$out"
}

# <delimiter> <value>: inverse of gh_safe_space, prints the value with every delimiter replaced by a space
gh_restore_space() {
  local out=$2
  out=${out//"$1"/ }
  echo "$out"
}

# <file> <key> <value>: never writes a multiline value, it is flattened with gh_list
_github_file() {
  local value=$3
  [[ "$value" != *$'\n'* ]] || value=$(gh_list "$value") || exit 1
  echo "$2=$value" >> "$1"
}

# escapes the message of a workflow command
_github_escape() {
  local s=$1
  s=${s//'%'/'%25'}
  s=${s//$'\r'/'%0D'}
  s=${s//$'\n'/'%0A'}
  echo "$s"
}

# <level> <message> <title> <file> <line>
_github_annotation() {
  local properties=()
  [ -z "$3" ] || properties+=("title=$3")
  [ -z "$4" ] || properties+=("file=$4")
  [ -z "$5" ] || properties+=("line=$5")
  local joined
  joined=$(IFS=,; echo "${properties[*]}")
  echo "::$1${joined:+ $joined}::$(_github_escape "$2")"
}

# <file>: sources a file, looked up as given, then in the action folder, then in the workspace
gh_load() {
  local file
  for file in "$1" "$GITHUB_ACTION_PATH/$1" "$GITHUB_WORKSPACE/$1"
  do
    if [ -f "$file" ]
    then
      source "$file"
      return
    fi
  done
  gh_fail "file not found: $1"
}
