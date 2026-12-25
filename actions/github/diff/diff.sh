# <to> <from>: JSON of the compare API of the repository
compare_api() {
  curl -L -H "Accept: application/vnd.github+json" \
    -H "Authorization: Bearer $GH_TOKEN" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "https://api.github.com/repos/$GITHUB_REPOSITORY/compare/$1...$2"
}

# <from> <base>: names changed since the merge base, computed by git; fails when git cannot get the commits
git_names() {
  local base=$2
  git rev-parse --git-dir > /dev/null 2>&1 \
    && git fetch --no-tags --depth=1 origin "$base" \
    && base=$(git rev-parse FETCH_HEAD) \
    && git fetch --no-tags --depth=1 origin "$1" \
    && git diff --name-only "$base" FETCH_HEAD
}

# <names>: the names in reverse order, space separated (a space inside a name is encoded as `~`, see gh_list)
reverse_names() {
  local files='' name names
  read -ra names <<< "$1"
  for name in "${names[@]}"
  do
    files="$name $files"
  done
  printf '%s\n' "${files% }"
}

# <file>: nearest parent folder that is a module (npm, Maven, Gradle or Cargo build root), or the repository root
module_root() {
  local parent
  parent=$(dirname "$1")
  while [ "$parent" != "." ] && [ "$parent" != "/" ] && [ "$parent" != "$GITHUB_WORKSPACE" ] \
    && [ ! -f "$parent/package.json" ] && [ ! -f "$parent/pom.xml" ] \
    && [ ! -f "$parent/settings.gradle.kts" ] && [ ! -f "$parent/settings.gradle" ] \
    && [ ! -f "$parent/Cargo.toml" ]
  do
    parent=$(dirname "$parent")
  done
  echo "$parent"
}
