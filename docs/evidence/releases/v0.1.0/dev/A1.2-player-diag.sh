#!/usr/bin/env bash
# Diagnostics of `racket -l zork/sources -- fetch` against a disposable player
# copy ($P: zork/ and sources.lock.json only) whose .cache was cloned from GitHub.
set -u
P=$1
case "$P" in "${TMPDIR:-/tmp}"/*) ;; *) echo "refusing: $P is not a disposable copy under \$TMPDIR" >&2; exit 2;; esac
cd "$P"
export PLTCOLLECTS=":$P"
CO=$P/.cache/upstream/mdlzork
F=$CO/mdlzork_771212/patched_confusion/77defs.mud
step() { echo; echo "\$ $*"; "$@"; echo "[exit $?]"; }

echo "== repeat run (no-op)"
step racket -l zork/sources -- fetch

echo "== --update on a checkout already at the pin"
step racket -l zork/sources -- fetch --update

echo "== modified checkout"
cp "$F" "$P/77defs.mud.orig"
printf ';changed\n' >> "$F"
step racket -l zork/sources -- fetch
step racket zork/sources.rkt
cp "$P/77defs.mud.orig" "$F"
step racket -l zork/sources -- fetch

echo "== wrong remote (origin URL edited in .git/config)"
cp "$CO/.git/config" "$P/config.orig"
sed -i 's#url = https://github.com/heasm66/mdlzork.git#url = https://github.com/example/other.git#' "$CO/.git/config"
step racket -l zork/sources -- fetch
cp "$P/config.orig" "$CO/.git/config"

echo "== not a git repository"
mv "$CO" "$P/mdlzork.real"
mkdir -p "$CO"; echo mine > "$CO/notes.txt"
step racket -l zork/sources -- fetch
rm -r "$CO"; mv "$P/mdlzork.real" "$CO"

echo "== git not on PATH"
mkdir -p "$P/empty-path"
step env PATH="$P/empty-path" "$(command -v racket)" -l zork/sources -- fetch

echo "== usage errors"
step racket -l zork/sources -- fetch --bogus
step racket -l zork/sources -- fetch --source-root x

echo "== back to normal"
step racket -l zork/sources -- fetch
