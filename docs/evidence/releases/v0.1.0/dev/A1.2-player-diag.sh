#!/usr/bin/env bash
# Diagnostics of `racket -l zork/sources -- fetch` against a disposable player
# copy ($P: zork/ and sources.lock.json only) whose .cache was cloned from GitHub.
set -u
P=$1
case "$P" in "${TMPDIR:-/tmp}"/*) ;; *) echo "refusing: $P is not a disposable copy under \$TMPDIR" >&2; exit 2;; esac
cd "$P" || { echo "refusing: no player copy at $P" >&2; exit 2; }
export PLTCOLLECTS=":$P"
CO=$P/.cache/upstream/mdlzork
F=$CO/mdlzork_771212/patched_confusion/77defs.mud
# step EXPECTED CMD...: runs CMD, prints its exit status, and records a
# mismatch; the script exits 1 if any status differs from EXPECTED.
bad=0
step() { want=$1; shift; echo; echo "\$ $*"; "$@"; got=$?
  echo "[exit $got, expected $want]"
  [ "$got" = "$want" ] || { echo "UNEXPECTED EXIT STATUS"; bad=1; }; }

echo "== repeat run (no-op)"
step 0 racket -l zork/sources -- fetch

echo "== --update on a checkout already at the pin"
step 0 racket -l zork/sources -- fetch --update

echo "== modified checkout"
cp "$F" "$P/77defs.mud.orig"
printf ';changed\n' >> "$F"
step 1 racket -l zork/sources -- fetch
step 1 racket zork/sources.rkt
cp "$P/77defs.mud.orig" "$F"
step 0 racket -l zork/sources -- fetch

echo "== wrong remote (origin URL edited in .git/config)"
cp "$CO/.git/config" "$P/config.orig"
sed -i 's#url = https://github.com/heasm66/mdlzork.git#url = https://github.com/example/other.git#' "$CO/.git/config"
step 1 racket -l zork/sources -- fetch
cp "$P/config.orig" "$CO/.git/config"

echo "== not a git repository"
mv "$CO" "$P/mdlzork.real"
mkdir -p "$CO"; echo mine > "$CO/notes.txt"
step 1 racket -l zork/sources -- fetch
rm -r "$CO"; mv "$P/mdlzork.real" "$CO"

echo "== git not on PATH"
mkdir -p "$P/empty-path"
step 2 env PATH="$P/empty-path" "$(command -v racket)" -l zork/sources -- fetch

echo "== usage errors"
step 2 racket -l zork/sources -- fetch --bogus
step 2 racket -l zork/sources -- fetch --source-root x

echo "== back to normal"
step 0 racket -l zork/sources -- fetch
exit "$bad"
