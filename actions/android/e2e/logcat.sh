#!/usr/bin/env bash
# Saves the last 5000 logcat lines of each device in the output folder of the flows (read when a flow fails).
#   logcat.sh <output folder> <serial>[,<serial>...]
set -euo pipefail
[ -n "${2:-}" ] || { echo "usage: logcat.sh <output folder> <serial>[,<serial>...]" >&2; exit 2; }
mkdir -p "$1"
for serial in ${2//,/ }
do
  adb -s "$serial" logcat -d -t 5000 > "$1/logcat-${serial//[:.]/_}.txt" 2> /dev/null || true
done
