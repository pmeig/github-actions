#!/usr/bin/env bash
# Deletes the artifacts of THIS run whose name starts with PREFIX (the parts the scan has just read).
# Env: PREFIX, GH_TOKEN (permission `actions: write`), GITHUB_REPOSITORY, GITHUB_RUN_ID. A refusal is a warning:
# the analysis is done.
set -euo pipefail
prefix=${PREFIX%\*}
[[ "$prefix" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "::error title=sonar::invalid artifact prefix: '$prefix'"; exit 1; }

warn() { echo "::warning title=sonar::$* (permission actions: write needed)"; }

list=$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/artifacts?per_page=100" \
  --jq '.artifacts[] | "\(.id) \(.name)"') || { warn "artifacts not listed, none deleted"; exit 0; }
while read -r id name
do
  [[ -n "$id" && "$name" == "$prefix"* ]] || continue
  if gh api -X DELETE "repos/$GITHUB_REPOSITORY/actions/artifacts/$id" > /dev/null
  then
    echo "artifact deleted: $name"
  else
    warn "artifact not deleted: $name"
  fi
done <<< "$list"
