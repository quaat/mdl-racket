#!/usr/bin/env bash
# Without network (github.com denied by the sandbox proxy): repeat run,
# --update, a fresh clone, and a copied checkout in a new player copy.
set -u
P=$1
case "$P" in "${TMPDIR:-/tmp}"/*) ;; *) echo "refusing: $P is not a disposable copy under \$TMPDIR" >&2; exit 2;; esac
# step EXPECTED CMD...: runs CMD, prints its exit status, and records a
# mismatch; the script exits 1 if any status differs from EXPECTED.
bad=0
step() { want=$1; shift; echo; echo "\$ $*"; "$@"; got=$?
  echo "[exit $got, expected $want]"
  [ "$got" = "$want" ] || { echo "UNEXPECTED EXIT STATUS"; bad=1; }; }
cd "$P" || { echo "refusing: no player copy at $P" >&2; exit 2; }
export PLTCOLLECTS=":$P"
echo "== offline: repeat run on the fetched copy"
step 0 racket -l zork/sources -- fetch
echo "== offline: --update"
step 1 racket -l zork/sources -- fetch --update

Q=$P-offline; [ -e "$Q" ] && { echo "refusing: $Q exists" >&2; exit 2; }; mkdir -p "$Q"; cp -r "$P/zork" "$P/sources.lock.json" "$Q/"
cd "$Q"; export PLTCOLLECTS=":$Q"
echo "== offline: fresh player copy, no .cache"
step 1 racket -l zork/sources -- fetch

R=$P-copied; [ -e "$R" ] && { echo "refusing: $R exists" >&2; exit 2; }; mkdir -p "$R"; cp -r "$P/zork" "$P/sources.lock.json" "$R/"
cp -r "$P/.cache" "$R/.cache"
cd "$R"; export PLTCOLLECTS=":$R"
echo "== offline: checkout copied (cp -r) into a new player copy"
step 0 racket -l zork/sources -- fetch
exit "$bad"
