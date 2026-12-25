# Shell functions of the microsoft store actions, only definitions: source it, nothing runs.

# ends the step: with AUTO true or 1 a warning and the output result=<$1> (skipped), else an error. <result> <message>
stop() {
  if [ "$AUTO" = true ] || [ "$AUTO" = 1 ]
  then
    echo "::warning::$2: skipped"
    echo "result=$1" >> "$GITHUB_OUTPUT"
    exit 0
  fi
  echo "::error::$2"
  exit 1
}

# a version a.b.c[.d] found in $1, as a.b.c.d
version_of() { echo "$1" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 | awk -F. '{ printf "%d.%d.%d.%d", $1, $2, $3, $4 + 0 }'; }

# 0 when $1 > $2
newer() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n -k4,4n | tail -n1)" = "$1" ] && [ "$1" != "$2" ]; }
