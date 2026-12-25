binaries() {
  local key=$1 folder
  shift
  for folder in "$@"
  do
    [ -d "$folder" ] || continue
    to_entries 'copy' "$key" "$folder"
  done
}
