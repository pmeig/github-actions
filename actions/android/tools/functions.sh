# Shell functions of the android actions, only definitions: source it, nothing runs.
# The emulator ones read and set variables of the caller (IMAGE, EMULATOR_ARGS, DEVICE, ANDROID_API, IMAGE_TYPE,
# SNAPSHOT_TIMEOUT, IMAGE_TIMEOUT, ACTION_PATH, label, gpu_docker, GITHUB_RUN_ID, GITHUB_JOB, RUNNER_NAME): call them
# from the step that starts the emulators.

# diagnostic of a Redroid device that does not come up. <container> [serial]
redroid_diagnose() {
  local name=$1 serial=${2:-none}
  echo "::group::Redroid diagnostic: $name"
  docker ps -a --filter "name=$name" --format 'container: {{.Status}}'
  echo "--- ADB devices"
  adb devices -l
  if [ "$serial" != 'none' ]
  then
    echo "--- Android boot state"
    timeout 10 adb -s "$serial" shell getprop sys.boot_completed 2>&1 | tr -d '\r' || true
  fi
  echo "--- Docker logs (last 120 lines)"
  docker logs --tail 120 "$name" 2>&1 || echo "::warning::could not read Docker logs for $name"
  echo "--- Host"
  uname -a
  uptime
  free -m
  docker stats --no-stream "$name" 2>&1 || echo "::warning::could not read Docker stats for $name"
  echo "::endgroup::"
}

# diagnostic of an emulator that does not come up: what the image says, its log, adb, the load of the host. <container> <serial>
emulator_diagnose() {
  local name=$1 serial=$2
  echo "::group::diagnostic of $name"
  echo "device_status of the image: $(docker exec "$name" cat device_status 2>&1 | head -c 200)"
  docker ps -a --filter "name=$name" --format 'container: {{.Status}}'
  echo "--- adb (runner): $(adb devices | tr '\n' ' ')"
  echo "--- boot_completed: $(timeout 10 adb -s "$serial" shell getprop sys.boot_completed 2>&1 | tr -d '\r')"
  echo "--- docker logs (last 80 lines)"
  docker logs --tail 80 "$name" 2>&1 || true
  echo "--- host"
  uptime
  docker stats --no-stream --format '{{.Name}}: cpu {{.CPUPerc}}, memory {{.MemUsage}}' $(docker ps -q --filter "label=$label") 2>&1 || true
  echo "::endgroup::"
}

# Android booted, asked to adb INSIDE the container (the snapshot is taken there, from the console of the emulator)
booted_in() {
  [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == 'true' ] \
    && [ "$(timeout 10 docker exec "$1" adb -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n ')" == '1' ] \
    && timeout 10 docker exec "$1" adb -s emulator-5554 shell pm path android > /dev/null 2>&1
}

# boots one emulator, saves its state as the quick boot snapshot and keeps the container as the image $1
build_warm_image() {
  local tag=$1 name="warm-${GITHUB_RUN_ID}-${GITHUB_JOB}-${RUNNER_NAME}" deadline=$((SECONDS + SNAPSHOT_TIMEOUT)) clean="warm-clean-${GITHUB_RUN_ID}-${GITHUB_JOB}-${RUNNER_NAME}"
  docker rm -f "$name" "$clean" > /dev/null 2>&1 || true
  docker run -d --name "$name" --label "$label" --device /dev/kvm "${gpu_docker[@]}" \
    -e EMULATOR_DEVICE="$DEVICE" -e EMULATOR_ADDITIONAL_ARGS="$EMULATOR_ARGS" \
    -e WEB_VNC=false -e WEB_LOG=false -e APPIUM=false "$IMAGE" > /dev/null || return 1
  until booted_in "$name"
  do
    (( SECONDS > deadline )) && { echo "::warning::the emulator of the snapshot did not boot in ${SNAPSHOT_TIMEOUT}s"; return 1; }
    sleep 5
  done
  sleep 20 # the system settles before its state is kept
  docker exec "$name" adb -s emulator-5554 emu avd snapshot save default_boot 2>&1 | tr -d '\r' | grep -qx 'OK' || return 1
  docker stop -t 60 "$name" > /dev/null || return 1
  # what the stopped container still holds would prevent the next start: the image removes the first line of /etc/passwd
  # at every start (so root is lost after a commit), and X11 and emulator locks of the previous run
  local root_line user entrypoint cmd changes=()
  # the root line of the ORIGINAL image, whatever it is (found, not written here): the image starts with `sudo`
  # (chown of /dev/kvm) and fails with "unknown user root" when the line is missing
  root_line=$(docker run --rm --entrypoint sh "$IMAGE" -c 'grep -m1 "^root:" /etc/passwd') || return 1
  [ -n "$root_line" ] || return 1
  # the cleaning container below runs as root with another entrypoint: the image keeps those of the original one
  user=$(docker inspect -f '{{.Config.User}}' "$IMAGE")
  entrypoint=$(docker inspect -f '{{json .Config.Entrypoint}}' "$IMAGE")
  cmd=$(docker inspect -f '{{json .Config.Cmd}}' "$IMAGE")
  [ -n "$user" ] && changes+=(--change "USER $user")
  [ "$entrypoint" != 'null' ] && changes+=(--change "ENTRYPOINT $entrypoint")
  [ "$cmd" != 'null' ] && changes+=(--change "CMD $cmd")
  docker commit "$name" "$tag" > /dev/null || return 1
  # root line put back from inside the container (the file is rewritten in place, not replaced)
  # (user 0, not "root": the name is looked up in the very file that lacks it)
  docker run --name "$clean" --user 0 --entrypoint sh -e ROOT_LINE="$root_line" "$tag" -c \
    'grep -q "^root:" /etc/passwd || { { printf "%s\n" "$ROOT_LINE"; cat /etc/passwd; } > /tmp/passwd.new && cat /tmp/passwd.new > /etc/passwd; }
     rm -rf /tmp/passwd.new /tmp/.X0-lock /tmp/.X11-unix/* /tmp/android* /tmp/hostapd* /tmp/netsim.ini /tmp/adb.*.log /home/androidusr/emulator/*.lock' || return 1
  docker commit "${changes[@]}" "$clean" "$tag" > /dev/null || return 1
  # an image that cannot start is not kept
  warm_usable "$tag" || { echo "::warning::the snapshot $tag cannot run sudo (root user missing): not kept"; return 1; }
}

# an image of the snapshot is usable when it exists and its user can still run sudo (the image needs it at every start)
warm_usable() {
  docker image inspect "$1" > /dev/null 2>&1 \
    && docker run --rm --entrypoint sh "$1" -c 'sudo -n true' > /dev/null 2>&1
}

# image of the emulators started from a snapshot: built once per Docker host and per image/device/arguments
warm_image() {
  local key="$IMAGE"
  [ "$ANDROID_API" != '34' ] && key="$IMAGE $(docker image inspect -f "{{.Id}}" "$IMAGE")"
  local tag="pmeig-emulator-warm:$(printf "%s|%s|%s" "$key" "$DEVICE" "$EMULATOR_ARGS" | sha1sum | cut -c1-12)"
  local wbuilt=reused
  local lock="pmeig-warm-lock-${tag##*:}" deadline=$((SECONDS + SNAPSHOT_TIMEOUT)) locked=1 created
  # the lock is a Docker network: creating it is atomic on the host shared by the runners, and its label makes
  # android/emulator/stop (docker/cleanup) remove it with the job, even when the job is killed
  while ! warm_usable "$tag"
  do
    if docker network create --label "$label" "$lock" > /dev/null 2>&1
    then
      locked=0
      break
    fi
    created=$(docker network inspect -f '{{.Created}}' "$lock" 2>/dev/null | cut -d. -f1)
    if [ -n "$created" ] && (( $(date +%s) - $(date -d "$created" +%s) > SNAPSHOT_TIMEOUT + 120 ))
    then
      echo "removing a stale lock of the snapshot ($lock)"
      docker network rm "$lock" > /dev/null 2>&1 || true
    fi
    (( SECONDS > deadline )) && break
    sleep 5
  done
  if (( locked == 0 ))
  then
    # another job may have built it between the check and the lock
    if ! warm_usable "$tag"
    then
      # a snapshot built by an earlier version of this action may exist but be broken: replaced
      docker image rm -f "$tag" > /dev/null 2>&1 || true
      echo "building the snapshot $tag (boots one emulator, once per Docker host)"
      if build_warm_image "$tag"
      then
        wbuilt=built
      else
        docker image rm "$tag" > /dev/null 2>&1 || true
      fi
      docker rm -f "warm-${GITHUB_RUN_ID}-${GITHUB_JOB}-${RUNNER_NAME}" "warm-clean-${GITHUB_RUN_ID}-${GITHUB_JOB}-${RUNNER_NAME}" > /dev/null 2>&1 || true
    fi
    docker network rm "$lock" > /dev/null 2>&1 || true
  fi
  if ! warm_usable "$tag"
  then
    echo "::warning::the snapshot is not available: the emulators boot Android normally"
    return 1
  fi
  IMAGE=$tag
  EMULATOR_ARGS="$EMULATOR_ARGS -no-snapshot-save"
  echo "snapshot $tag: $wbuilt"
}

# Android above 14: image built from docker/Dockerfile (budtmo has no tag above 14), once per Docker host and per
# API level; its tag is android-emulator:api<API> (the one of docker compose build android-emulator), rebuilt when the label dockerfile.hash differs from the hash of this Dockerfile.
# IMAGE_TYPE (default google_apis) is the kind of system image: another one is another image, android-emulator:api<API>-<IMAGE_TYPE>
build_api_image() {
  local built=reused hash dir="$ACTION_PATH/docker" version tag lock deadline=$((SECONDS + IMAGE_TIMEOUT)) locked=1 created
  local type="${IMAGE_TYPE:-google_apis}" suffix=''
  case "$ANDROID_API" in
    33) version=13.0 ;;
    35) version=15.0 ;;
    36|36.*) version=16.0 ;;
    *) echo "::error::android-api '$ANDROID_API' is not supported (34 or 33 and 35 to 36.1)"; return 1 ;;
  esac
  hash=$(sha1sum < "$dir/Dockerfile" | cut -c1-12)
  [ "$type" != 'google_apis' ] && suffix="-$type"
  tag="android-emulator:api${ANDROID_API}${suffix}"
  lock="pmeig-image-lock-api${ANDROID_API}${suffix}"
  # current = exists and was not built from another Dockerfile (an image built by hand with compose has no label: kept)
  image_current() {
    local current
    current=$(docker image inspect -f '{{index .Config.Labels "dockerfile.hash"}}' "$tag" 2>/dev/null) || return 1
    [ -z "$current" ] && return 0
    [ "$current" == "$hash" ]
  }
  while ! image_current
  do
    if docker network create --label "$label" "$lock" > /dev/null 2>&1
    then
      locked=0
      break
    fi
    created=$(docker network inspect -f '{{.Created}}' "$lock" 2>/dev/null | cut -d. -f1)
    if [ -n "$created" ] && (( $(date +%s) - $(date -d "$created" +%s) > IMAGE_TIMEOUT + 120 ))
    then
      echo "removing a stale lock of the image ($lock)"
      docker network rm "$lock" > /dev/null 2>&1 || true
    fi
    (( SECONDS > deadline )) && { echo "::error::the image $tag was not built in ${IMAGE_TIMEOUT}s"; return 1; }
    sleep 5
  done
  if (( locked == 0 ))
  then
    if ! image_current
    then
      echo "building the image $tag (Android API $ANDROID_API, system image $type, once per Docker host)"
      docker build --label "dockerfile.hash=$hash" --build-arg "ANDROID_API=$ANDROID_API" --build-arg "ANDROID_VERSION=$version" \
        --build-arg "ANDROID_IMAGE_TYPE=$type" -t "$tag" "$dir" > /dev/null \
        || { docker network rm "$lock" > /dev/null 2>&1; echo "::error::build of $tag failed"; return 1; }
      built=built
    fi
    docker network rm "$lock" > /dev/null 2>&1 || true
  fi
  IMAGE=$tag
  echo "image $tag: $built (Android API $ANDROID_API, system image $type)"
}
