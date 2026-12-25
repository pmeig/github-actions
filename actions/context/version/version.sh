# version of the gradle project of the current folder: version= of gradle.properties first, else versionName / version of app/build.gradle.kts
gradle_version() {
  local version=''
  if [ -f gradle.properties ]
  then
    # no match is not an error (bash -e -o pipefail)
    version=$(grep -E '^\s*version\s*=' gradle.properties | head -1 | cut -d'=' -f2- | tr -d ' \r\t' || true)
  fi
  if [ -z "$version" ] && [ -f app/build.gradle.kts ]
  then
    version=$(sed -nE 's/^\s*(versionName|version)\s*=\s*"([^"]+)".*/\2/p' app/build.gradle.kts | head -1)
  fi
  echo "$version"
}

# version of the [package] or [workspace.package] of the Cargo.toml of the current folder (the first one of the file)
cargo_version() {
  local version=''
  if [ -f Cargo.toml ]
  then
    version=$(sed -nE 's/^[[:space:]]*version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' Cargo.toml | head -1)
  fi
  echo "$version"
}
