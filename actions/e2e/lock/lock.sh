#!/usr/bin/env bash
# Shared e2e lock of the host: held = a container named $LOCK_NAME exists (the daemon refuses a second one with that name).
# Same protocol as the local side (PC): name, labels pmeig.owner / pmeig.token, `sleep <ttl>` with --rm as expiry.
#   lock.sh acquire | release
set -euo pipefail

name="${LOCK_NAME:-pmeig-e2e-lock}"
ttl="${LOCK_TTL:-5400}"
max_wait="${LOCK_MAX_WAIT:-5400}"
interval="${LOCK_INTERVAL:-30}"
image="${LOCK_IMAGE:-alpine:latest}"
# computed from the job, not passed from acquire to release: release still finds its lock after an acquire cancelled half way
token="${LOCK_TOKEN:-ci-${GITHUB_RUN_ID:-}-${GITHUB_RUN_ATTEMPT:-}-${GITHUB_JOB:-}-${RUNNER_NAME:-}}"
repository="${GITHUB_REPOSITORY:-}"
owner="${LOCK_OWNER:-${repository#*/} ${GITHUB_HEAD_REF:-${GITHUB_REF_NAME:-}} run ${GITHUB_RUN_ID:-} ${GITHUB_JOB:-}}"

fail() {
  echo "::error::e2e lock: $1"
  exit 1
}

holder_of_lock() {
  docker inspect --type container -f '{{index .Config.Labels "pmeig.owner"}}' "$name" 2> /dev/null || echo 'unknown (just released)'
}

acquire() {
  local output waited
  SECONDS=0
  while true
  do
    if output=$(docker run -d --rm --name "$name" --label "pmeig.owner=$owner" --label "pmeig.token=$token" "$image" sleep "$ttl" 2>&1)
    then
      echo "e2e lock '$name' acquired by: $owner (expires in ${ttl} s)"
      return 0
    fi
    # only the name conflict means busy: anything else (daemon, image) must never pass for an acquired or a busy lock
    [[ "$output" == *'container name'*'is already in use'* ]] || fail "docker run failed: $output"
    waited=$SECONDS
    (( waited < max_wait )) || fail "still held after ${waited} s by: $(holder_of_lock)"
    echo "e2e lock '$name' busy, held by: $(holder_of_lock) (waited ${waited} s of ${max_wait} s)"
    sleep "$(( max_wait - waited < interval ? max_wait - waited : interval ))"
  done
}

release() {
  local output id holder
  if ! output=$(docker inspect --type container -f '{{.Id}} {{index .Config.Labels "pmeig.token"}}' "$name" 2>&1)
  then
    # not any "no such": an unreachable socket says "no such file or directory", which is not "not held"
    [[ "${output,,}" == *'no such object'* || "${output,,}" == *'no such container'* ]] || fail "docker inspect failed: $output"
    echo "e2e lock '$name' not held: nothing to release"
    return 0
  fi
  read -r id holder <<< "$output"
  if [[ "$holder" != "$token" ]]
  then
    echo "e2e lock '$name' held by: $(holder_of_lock), not by this job: left in place"
    return 0
  fi
  # by id: a lock taken by someone else since the inspect above has another one
  if ! output=$(docker rm -f "$id" 2>&1)
  then
    [[ "$output" == *'No such container'* || "$output" == *'already in progress'* ]] || fail "docker rm failed: $output"
  fi
  echo "e2e lock '$name' released"
}

case "${1:-}" in
  acquire) acquire ;;
  release) release ;;
  *) fail "mode must be acquire or release, not '${1:-}'" ;;
esac
