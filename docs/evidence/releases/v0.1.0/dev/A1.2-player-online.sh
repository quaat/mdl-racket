#!/usr/bin/env bash
# Player copy ($P: zork/ and sources.lock.json from worktree $W), first fetch
# from GitHub, then the diagnostics script. Needs network to github.com.
set -u
W=$1; P=$2; D=$(cd "$(dirname "$0")" && pwd)
case "$P" in "${TMPDIR:-/tmp}"/*) ;; *) echo "refusing: $P is not under \$TMPDIR" >&2; exit 2;; esac
[ -e "$P" ] && { echo "refusing: $P exists (use a new directory under \$TMPDIR)" >&2; exit 2; }
mkdir -p "$P"
cp -r "$W/zork" "$W/sources.lock.json" "$P/"
rm -rf "$P/zork/compiled"
cd "$P"
echo "\$ racket -l zork/sources -- fetch      # fresh player copy, no .cache"
start=$(date +%s.%N)
PLTCOLLECTS=":$P" racket -l zork/sources -- fetch; echo "[exit $?]"
end=$(date +%s.%N)
echo "(elapsed $(echo "$end - $start" | bc) s)"
bash "$D/A1.2-player-diag.sh" "$P"
