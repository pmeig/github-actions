#!/usr/bin/env bash
# Tests of lock.sh against a real Docker daemon, on a throwaway lock name (never the real one): bash actions/e2e/lock/test.sh
# the conditions of `check` are single quoted on purpose: it evaluates them, with the helpers and the results of `run`
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

lock="$(dirname "$0")/lock.sh"
export LOCK_NAME="pmeig-e2e-lock-test-$$-$RANDOM"
export LOCK_INTERVAL=1
failures=0
work=$(mktemp -d)

cleanup() {
  docker rm -f "$LOCK_NAME" > /dev/null 2>&1
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

check() {
  if eval "$2"
  then
    echo "ok   $1"
  else
    echo "FAIL $1"
    failures=$((failures + 1))
  fi
}

# run lock.sh: status in $status, output in $output; the first argument is the mode, the others are VARIABLE=value
run() {
  local mode=$1
  shift
  output=$(env "$@" bash "$lock" "$mode" 2>&1)
  status=$?
}

held() {
  docker inspect --type container "$LOCK_NAME" > /dev/null 2>&1
}

label() {
  docker inspect -f "{{index .Config.Labels \"$1\"}}" "$LOCK_NAME"
}

gone_within() {
  local _
  for _ in $(seq 1 "$1")
  do
    held || return 0
    sleep 1
  done
  return 1
}

run release LOCK_TOKEN=a
check 'release of a free lock is a no-op' '[[ $status == 0 && $output == *"nothing to release"* ]]'

run acquire LOCK_TOKEN=a LOCK_OWNER='budget feat/x run 1 e2e' LOCK_TTL=120
check 'acquire of a free lock' '[[ $status == 0 && $output == *acquired* ]] && held'
check 'labels of the protocol' '[[ $(label pmeig.token) == a && $(label pmeig.owner) == "budget feat/x run 1 e2e" ]]'
check 'sleep ttl and --rm' '[[ $(docker inspect -f "{{json .Config.Cmd}} {{.HostConfig.AutoRemove}}" "$LOCK_NAME") == "[\"sleep\",\"120\"] true" ]]'

run acquire LOCK_TOKEN=b LOCK_MAX_WAIT=3
check 'name conflict: waits, prints the owner, fails at the max wait' \
  '[[ $status != 0 && $output == *busy*"budget feat/x run 1 e2e"* && $output == *"still held after"* && $output != *acquired* ]]'

run release LOCK_TOKEN=b
check 'release with another token leaves the lock' '[[ $status == 0 && $output == *"left in place"* ]] && held && [[ $(label pmeig.token) == a ]]'

run release LOCK_TOKEN=a
check 'release with our token removes the lock' '[[ $status == 0 && $output == *released* ]] && ! held'

run release LOCK_TOKEN=a
check 'second release is a no-op' '[[ $status == 0 && $output == *"nothing to release"* ]]'

run acquire LOCK_TOKEN=a LOCK_TTL=3
check 'short ttl: the lock removes itself' '[[ $status == 0 ]] && gone_within 20'

run acquire LOCK_TOKEN=a LOCK_TTL=5
run acquire LOCK_TOKEN=b LOCK_TTL=60 LOCK_MAX_WAIT=30
check 'a waiting acquire gets the lock at expiry' '[[ $status == 0 && $output == *busy*acquired* && $(label pmeig.token) == b ]]'

run release LOCK_TOKEN=a
check 'an expired holder cannot release the next one' '[[ $status == 0 ]] && held && [[ $(label pmeig.token) == b ]]'
run release LOCK_TOKEN=b

for i in 1 2 3 4 5 6
do
  env LOCK_TOKEN="race-$i" LOCK_MAX_WAIT=0 LOCK_TTL=60 bash "$lock" acquire > "$work/$i" 2>&1 &
done
wait
check 'six concurrent acquires: exactly one wins' '[[ $(grep -l "acquired by" "$work"/* | wc -l) == 1 ]]'
docker rm -f "$LOCK_NAME" > /dev/null

ci=(GITHUB_REPOSITORY=pmeig/budget GITHUB_HEAD_REF=ci/branch GITHUB_RUN_ID=42 GITHUB_RUN_ATTEMPT=1 GITHUB_JOB=e2e-web RUNNER_NAME=runner-1)
run acquire "${ci[@]}" LOCK_TTL=60
check 'CI owner and token come from the job' \
  '[[ $(label pmeig.owner) == "budget ci/branch run 42 e2e-web" && $(label pmeig.token) == ci-42-1-e2e-web-runner-1 ]]'
run release "${ci[@]}" RUNNER_NAME=runner-2
check 'same job on another runner does not release' 'held'
run release "${ci[@]}"
check 'release from the same job' '[[ $status == 0 ]] && ! held'

run acquire LOCK_TOKEN=a LOCK_IMAGE=pmeig.invalid/none:none LOCK_MAX_WAIT=30
check 'docker error other than the conflict fails at once' '[[ $status != 0 && $output == *"docker run failed"* && $output != *acquired* ]] && ! held'

run acquire LOCK_TOKEN=a DOCKER_HOST=unix:///nonexistent.sock
check 'acquire without daemon fails' '[[ $status != 0 && $output == *"docker run failed"* ]]'
run release LOCK_TOKEN=a DOCKER_HOST=unix:///nonexistent.sock
check 'release without daemon fails' '[[ $status != 0 ]]'

run steal
check 'unknown mode fails' '[[ $status != 0 ]]'

echo "failures: $failures"
exit $((failures > 0))
