#!/usr/bin/env bash
# Looks for the run holding the artifact ARTIFACT: successful, on BRANCH of this repository (never of a fork),
# the newest first. Writes found=true|false and run-id. Env: ARTIFACT, BRANCH, GH_TOKEN, GITHUB_REPOSITORY.
set -euo pipefail
[[ "$ARTIFACT" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "::error title=sonar::invalid artifact name: '$ARTIFACT'"; exit 1; }

runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=$ARTIFACT&per_page=100" --jq '.artifacts
  | sort_by(.created_at) | reverse | .[]
  | select((.expired | not) and .workflow_run.head_branch == env.BRANCH
      and .workflow_run.head_repository_id == .workflow_run.repository_id)
  | .workflow_run.id')
for run in $runs
do
  conclusion=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/${run%$'\r'}" --jq .conclusion)
  if [ "${conclusion%$'\r'}" = success ]
  then
    echo "$ARTIFACT: taken from run ${run%$'\r'}"
    printf 'found=true\nrun-id=%s\n' "${run%$'\r'}" >> "$GITHUB_OUTPUT"
    exit 0
  fi
done
echo "::notice title=sonar::no report $ARTIFACT in a successful run of $BRANCH (absent or expired): rebuild the module"
echo "found=false" >> "$GITHUB_OUTPUT"
