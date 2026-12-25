# <files> <filter> <accepted>: files (space separated, a space inside a name encoded as `~`) matching one filter (start=, end=, else contains) when accepted is true, else the files matching none
filter_files() {
  local all=$1 filter=$2 accepted=$3 files='' item name isValid filters index type value items
  if [ -z "$filter" ]
  then
    printf '%s\n' "$all"
    return
  fi
  read -ra items <<< "$all"
  read -ra filters <<< "$filter"
  for item in "${items[@]}"
  do
    name=$(gh_restore_space '~' "$item")
    isValid=false
    index=$((${#filters[@]} - 1))
    while [ "$isValid" == "false" ] && (( index >= 0 ))
    do
      type=${filters[$index]%%=*}
      value=${filters[$index]#*=}
      index=$(( index - 1))
      if [ "$type" == "start" ]
      then
        [[ "$name" == "$value"* ]] && isValid=true
      elif [ "$type" == "end" ]
      then
        [[ "$name" == *"$value" ]] && isValid=true
      else
        [[ "$name" == *"$value"* ]] && isValid=true
      fi
    done
    if [ "$isValid" == "$accepted" ]
    then
      files="$item $files"
    fi
  done
  printf '%s\n' "${files% }"
}
