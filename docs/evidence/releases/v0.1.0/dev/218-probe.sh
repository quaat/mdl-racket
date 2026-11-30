#!/usr/bin/env bash
# Issue #218 native reference probe: does pinned Confusion print the values of
# top-level forms (a) when they are FLOADed from a file and (b) when they are
# typed at the listener? Read-only with respect to the repository: every run
# happens in a fresh directory under $TMPDIR, never in .cache/upstream.
#
# Usage: bash docs/evidence/releases/v0.1.0/dev/218-probe.sh [MDLI]
set -euo pipefail

exe=${1:-"$(cd "$(dirname "$0")/../../../../.." && pwd)/.cache/build/confusion_patched/mdli"}
[ -x "$exe" ] || { echo "missing interpreter: $exe" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/mdl-218-probe.XXXXXX")
trap 'rm -rf "$work"' EXIT

forms='<+ 1 2>
<SETG X 5>
"str"
<PRINC "hi">
<DEFINE F (A) <+ .A 1>>
<F 4>
(1 2 3)
'

echo "interpreter: $exe"
echo "sha256: $(sha256sum "$exe" | cut -d' ' -f1)"

run() {  # $1 = case name, $2 = stdin text; cwd is a fresh directory
  local dir="$work/$1"
  mkdir -p "$dir"
  printf '%s' "$forms" > "$dir/probe.mud"
  local status=0
  (cd "$dir" && printf '%s' "$2" | TZ=UTC timeout 20 "$exe" > stdout 2> stderr) || status=$?
  echo "== case $1: exit=$status"
  echo "-- stdin:"
  printf '%s' "$2"
  echo "-- stdout after the LISTENING-AT-LEVEL banner (od -c):"
  sed -n '/^LISTENING-AT-LEVEL/,$p' "$dir/stdout" | od -c
  echo "-- stderr:"
  cat "$dir/stderr"
}

# (a) FLOAD of the file: only explicit output plus the listener's PRIN1 of
#     FLOAD's own value is expected.
run fload '<FLOAD "probe.mud">
<QUIT>
'
# (b) The same forms typed at the listener (stdin).
run listen "$forms<QUIT>
"
