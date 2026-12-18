#!/usr/bin/env bash
# Lists the flow files of a glob, one by one (a folder would be ONE flow for maestro/test), and writes `files=<a b c>` to $GITHUB_OUTPUT
# (stdout when unset). Run from the folder the glob is relative to.
#   list-flows.sh 'flows/*.yaml'
set -euo pipefail
[ -n "${1:-}" ] || { echo "usage: list-flows.sh <glob>" >&2; exit 2; }
shopt -s nullglob
# the glob is expanded here, not by the caller
# shellcheck disable=SC2206
files=($1)
(( ${#files[@]} > 0 )) || { echo "no flow matches '$1' in $(pwd)" >&2; exit 1; }
echo "${#files[@]} flow(s)" >&2
echo "files=${files[*]}" >> "${GITHUB_OUTPUT:-/dev/stdout}"
