# <section> <prefix>: names of the package.json section starting with the prefix, space separated
list_section() {
  local section=$1 prefix=$2 deps
  deps=$(jq -rc ".$section" package.json)
  if [ "$deps" == 'null' ]
  then
    deps='{}'
  fi
  echo "$deps" | jq -r --arg prefix "$prefix" 'keys | map(select(. | startswith($prefix))) | join(" ")'
}

# <package> <section>: @pmeig/ dependency names of one section of <package>/package.json, as a JSON array
scoped_section() {
  jq -rc ".$2 | if . == null then {} else . end | keys | map(select(. | startswith(\"@pmeig/\"))) | if . == null then [] else . end" "$1/package.json"
}

# <name> <path> <dependencies>: module item of the dependency graph, as JSON
module_item() {
  echo "{\"name\":\"$1\",\"dependencies\": $3, \"path\": \"$2\"}"
}

# <json> <item>: appends the item to the JSON array
append_item() {
  echo "$1" | jq -c --argjson item "$2" '. + [$item]'
}

# <modules json array>: paths of the modules, space separated (a space inside a path is encoded as `~`, restore it with gh_restore_space),
# ordered so every dependency is built before its dependents
order_paths() {
  local built modules='' item module name dependencies valid dependency value=''
  built="$(jq -r '(((.dependencies // {}) | keys) + ((.devDependencies // {}) | keys)) | join(" ")' package.json) "
  for item in $(gh_list "$(echo "$1" | jq -rc '.[]')")
  do
    modules="$modules$item "
  done
  while [ -n "$modules" ]
  do
    item=$(echo "$modules" | cut -d' ' -f1)
    modules=$(echo "$modules" | cut -d' ' -f2-)
    module=$(gh_restore_space '~' "$item")
    name=$(echo "$module" | jq -r '.name')
    dependencies=$(echo "$module" | jq -r '.dependencies | if . == null then [] else . end')
    valid='true'
    dependencies="$(echo "$dependencies" | jq -rc 'join(" ")') "
    while [ "$valid" == 'true' ] && [ -n "$dependencies" ]
    do
      dependency=$(echo "$dependencies" | cut -d' ' -f1)
      dependencies=$(echo "$dependencies" | cut -d' ' -f2-)
      if [[ " $built " != *" $dependency "* ]]
      then
        valid='false'
      fi
    done
    if [ "$valid" == 'true' ]
    then
      built="$built$name "
      value="$value $(gh_safe_space '~' "$(echo "$module" | jq -r '.path')")"
    else
      modules="$modules$item "
    fi
  done
  echo "${value:1}"
}
