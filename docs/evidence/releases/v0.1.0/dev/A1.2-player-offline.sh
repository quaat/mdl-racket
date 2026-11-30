#!/usr/bin/env bash
# Without network (github.com denied by the sandbox proxy): repeat run,
# --update, a fresh clone, and a copied checkout in a new player copy.
set -u
P=$1
case "$P" in "${TMPDIR:-/tmp}"/*) ;; *) echo "refusing: $P is not a disposable copy under \$TMPDIR" >&2; exit 2;; esac
step() { echo; echo "\$ $*"; "$@"; echo "[exit $?]"; }
cd "$P"
export PLTCOLLECTS=":$P"
echo "== offline: repeat run on the fetched copy"
step racket -l zork/sources -- fetch
echo "== offline: --update"
step racket -l zork/sources -- fetch --update

Q=$P-offline; [ -e "$Q" ] && { echo "refusing: $Q exists" >&2; exit 2; }; mkdir -p "$Q"; cp -r "$P/zork" "$P/sources.lock.json" "$Q/"
cd "$Q"; export PLTCOLLECTS=":$Q"
echo "== offline: fresh player copy, no .cache"
step racket -l zork/sources -- fetch

R=$P-copied; [ -e "$R" ] && { echo "refusing: $R exists" >&2; exit 2; }; mkdir -p "$R"; cp -r "$P/zork" "$P/sources.lock.json" "$R/"
cp -r "$P/.cache" "$R/.cache"
cd "$R"; export PLTCOLLECTS=":$R"
echo "== offline: checkout copied (cp -r) into a new player copy"
step racket -l zork/sources -- fetch
