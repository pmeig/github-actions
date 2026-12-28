# Downloads of a job through the cache mirror of the self-hosted runners (container dep-mirror). Run by actions/mirror/setup;
# sourced (functions only) by the actions that start their own containers. Where the mirror does not answer (GitHub-hosted
# runners, mirror stopped) nothing is redirected: every tool keeps its official source.

CARGO_MARKER='# dep-mirror (managed by pmeig/github-actions actions/mirror/setup): removed when the mirror does not answer'

# cargo_config <mirror url>: source replacement of crates.io; the checksums of Cargo.lock are still checked
cargo_config() {
  printf '%s\n[source.crates-io]\nreplace-with = "dep-mirror"\n[source.dep-mirror]\nregistry = "sparse+%s/crates/"\n' "$CARGO_MARKER" "$1"
}

# mirror_connect <container> <mirror url>: join the container to the network where it reaches the mirror; fails when it cannot
mirror_connect() {
  local host network
  host=${2#*://}
  host=${host%%[:/]*}
  for network in $(docker inspect -f '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}} {{end}}' "$(cat /etc/hostname)" 2> /dev/null)
  do
    if docker inspect -f '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}} {{end}}' "$host" 2> /dev/null | tr ' ' '\n' | grep -qx "$network"
    then
      docker network connect "$network" "$1" > /dev/null 2>&1 && return 0
    fi
  done
  return 1
}

set_env() {
  echo "$1=$2" >> "$GITHUB_ENV"
}

maven() {
  local settings="$RUNNER_TEMP/dep-mirror-maven-settings.xml"
  # global settings (-gs): merged with any settings.xml of the job (-s included). It replaces the default global settings, whose
  # http blocker is kept, without the mirror (some plugins apply the mirrors a second time)
  cat > "$settings" <<XML
<settings>
  <mirrors>
    <mirror><id>dep-mirror-central</id><mirrorOf>central</mirrorOf><url>$1/maven2/</url></mirror>
    <mirror><id>maven-default-http-blocker</id><mirrorOf>external:http:*,!dep-mirror-central</mirrorOf><url>http://0.0.0.0/</url><blocked>true</blocked></mirror>
  </mirrors>
</settings>
XML
  [[ " ${MAVEN_ARGS:-} " == *" $settings "* ]] || set_env MAVEN_ARGS "${MAVEN_ARGS:+$MAVEN_ARGS }-gs $settings"
}

# the wrapper keeps a distribution already in its folder instead of downloading it: it is put there from the mirror once its
# sha256 matches the one published by services.gradle.org (the files of the repository are not touched)
gradle_distributions() {
  local properties url file hash dir sha part
  command -v python3 > /dev/null || return 0
  while IFS= read -r properties
  do
    url=$(sed -n 's/^distributionUrl=//p' "$properties" | tr -d '\\\r')
    [[ "$url" =~ ^https://services\.gradle\.org/distributions/(gradle-[A-Za-z0-9.+-]+\.zip)$ ]] || continue
    file=${BASH_REMATCH[1]}
    # folder of the wrapper: base 36 of the md5 of the URL
    hash=$(python3 -c 'import hashlib, sys
n = int(hashlib.md5(sys.argv[1].encode()).hexdigest(), 16)
s = ""
while n:
    n, r = divmod(n, 36)
    s = "0123456789abcdefghijklmnopqrstuvwxyz"[r] + s
print(s)' "$url")
    dir="${GRADLE_USER_HOME:-$HOME/.gradle}/wrapper/dists/${file%.zip}/$hash"
    if [ -f "$dir/$file.ok" ] || [ -f "$dir/$file" ]
    then
      continue
    fi
    sha=$(curl -fsSL -m 30 "$url.sha256" 2> /dev/null || true)
    [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "[mirror] no checksum of $file: the wrapper downloads it itself"; continue; }
    mkdir -p "$dir"
    part="${dir:?}/${file:?}.mirror"
    if curl -fsS -m 600 -o "$part" "$1/gradle/$file" && echo "$sha  $part" | sha256sum -c --status
    then
      mv "$part" "$dir/$file"
      echo "[mirror] $file taken from $1 (sha256 checked)"
    else
      rm -f -- "${part:?}"
      echo "[mirror] $file not available on $1: the wrapper downloads it itself"
    fi
  done < <(find "$GITHUB_WORKSPACE" -maxdepth 6 -path '*/gradle/wrapper/gradle-wrapper.properties' -not -path '*/node_modules/*' 2> /dev/null)
}

main() {
  local base=${MIRROR_URL:-${DEP_MIRROR_URL:-http://dep-mirror}} up='' cargo
  base=${base%/}
  ! curl -fsS -m 2 -o /dev/null "$base/healthz" 2> /dev/null || up=$base
  echo "url=$up" >> "$GITHUB_OUTPUT"

  # beside the checkout, not in it: cargo reads it from every folder of the repository, and git never sees it
  cargo="$(dirname "$GITHUB_WORKSPACE")/.cargo/config.toml"

  if [ -z "$up" ]
  then
    echo "[mirror] $base does not answer: official sources"
    if grep -qsxF "$CARGO_MARKER" "$cargo"
    then
      rm -f -- "${cargo:?}"
    fi
    # the ~/.npmrc of the runners names the mirror as registry
    if grep -qs "^registry=$base/npm/" "$HOME/.npmrc"
    then
      set_env npm_config_registry https://registry.npmjs.org/
      set_env pnpm_config_registry https://registry.npmjs.org/
    fi
    return 0
  fi

  echo "[mirror] downloads through $up"
  maven "$up"
  [ -n "${RUSTUP_DIST_SERVER:-}" ] || set_env RUSTUP_DIST_SERVER "$up/rustup"
  # Robolectric downloads android-all itself, past Gradle and its mirror init script
  [[ "${JAVA_TOOL_OPTIONS:-}" == *robolectric.dependency.repo.url=* ]] \
    || set_env JAVA_TOOL_OPTIONS "${JAVA_TOOL_OPTIONS:+$JAVA_TOOL_OPTIONS }-Drobolectric.dependency.repo.url=$up/maven2"
  if [ ! -f "$cargo" ] || grep -qxF "$CARGO_MARKER" "$cargo"
  then
    mkdir -p "$(dirname "$cargo")"
    cargo_config "$up" > "$cargo"
  fi
  gradle_distributions "$up"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]
then
  set -euo pipefail
  main
fi
