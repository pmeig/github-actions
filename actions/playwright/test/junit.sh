# junit report helpers, only definitions: source it, nothing runs.

# <testsuites line> <attribute>: value of the attribute
junit_count() { sed -n "s/.* $2=\"\([0-9]*\)\".*/\1/p" <<< "$1"; }

# <testsuites line>: prints the totals, fails unless tests ran and none failed, errored or was skipped
junit_check() {
  local line=$1
  echo "e2e: $(junit_count "$line" tests) tests, $(junit_count "$line" failures) failures, $(junit_count "$line" errors) errors, $(junit_count "$line" skipped) skipped"
  [ "$(junit_count "$line" tests)" -gt 0 ] && [ "$(junit_count "$line" failures)" = 0 ] \
    && [ "$(junit_count "$line" errors)" = 0 ] && [ "$(junit_count "$line" skipped)" = 0 ]
}
