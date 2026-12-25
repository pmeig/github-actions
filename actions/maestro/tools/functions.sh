# Shell functions of the maestro actions, only definitions: source it, nothing runs.
source "$(dirname "${BASH_SOURCE[0]}")/../../shell/github/github.sh"

# Select the flows touched by a change. They read the variables of the caller: work (folder holding stats and
# chunk-*.json of the compare), FILES (changed files, space separated, a space inside a name encoded as `~`), MANIFEST (json), compare (empty: no compare).

# lines of the change in a file (new numbering): an added line, and for a deleted one the place where it was (the line
# before and the line after). From the patch of the compare; nothing printed = no patch (too big...), the whole file counts.
changed_lines() {
  local file=$1
  jq -r --arg f "$file" '[.files[]? | select(.filename == $f) | .patch // empty] | first // empty' "$work"/chunk-*.json 2>/dev/null \
    | awk '
        /^@@/ { match($0, /\+[0-9]+/); n = substr($0, RSTART + 1, RLENGTH - 1) + 0; any = 1; next }
        /^\\/ { next }
        /^\+/ { print n; n++; next }
        /^-/  { print n - 1; print n; next }
        /^ /  { n++ }
      '
}

# a group of `lines` is touched when a changed file of it has a line of the change in a range of the group (or when the
# ranges cannot be trusted: no sha, another sha, no patch)
lines_touched() {
  local group=$1 file recorded current changed
  while read -r file
  do
    [[ " $FILES " == *" $(gh_safe_space '~' "$file") "* ]] || continue
    recorded=$(jq -r --arg f "$file" '.shas[$f] // empty' "$MANIFEST")
    current=$(FILE="$file" awk -F'\t' '$1 == ENVIRON["FILE"] { print $5; exit }' "$work/stats")
    changed=$(changed_lines "$file")
    if [ -z "$compare" ] || [ -z "$recorded" ] || [ "$recorded" != "$current" ] || [ -z "$changed" ]
    then
      return 0
    fi
    jq -r --arg g "$group" --arg f "$file" '.lines[$g][$f][]? | "\(.[0]) \(.[1])"' "$MANIFEST" > "$work/ranges"
    echo "$changed" > "$work/changed"
    # a line of the change inside a range
    awk 'NR == FNR { first[++count] = $1; last[count] = $2; next }
         { for (i = 1; i <= count; i++) if ($1 >= first[i] && $1 <= last[i]) { found = 1; exit } }
         END { exit !found }' "$work/ranges" "$work/changed" && return 0
  done < <(jq -r --arg g "$group" '.lines[$g] // {} | keys[]' "$MANIFEST")
  return 1
}

# true when a changed file starts with one of the prefixes given on stdin
touched() {
  local prefix file
  while read -r prefix
  do
    [ -n "$prefix" ] || continue
    for file in $FILES
    do
      file=$(gh_restore_space '~' "$file")
      [[ "$file" == "$prefix"* ]] && return 0
    done
  done
  return 1
}

# an entry of a flow is touched: a group of `lines` by its lines, any other group by its paths, a path by itself
entry_touched() {
  local entry=$1
  if [ "$(jq -r --arg g "$entry" 'if (.lines // {})[$g] then "lines" else "" end' "$MANIFEST")" == 'lines' ]
  then
    lines_touched "$entry"
  else
    touched < <(jq -r --arg e "$entry" '.groups as $groups | if $groups[$e] then $groups[$e][] else $e end' "$MANIFEST")
  fi
}
