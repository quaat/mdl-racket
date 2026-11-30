#!/usr/bin/env bash
# Release smoke test through the public install and launch paths (#214 A5;
# ADR-0066 release checks "installation" and "persistence").
#
#   scripts/release_smoke.sh install       # make release-smoke-install
#   scripts/release_smoke.sh persistence   # make release-smoke-persistence
#
# Both modes start the same way, as a player would (README "Quick start"):
#   - clone the committed HEAD of this repository into a new directory under
#     $TMPDIR (nothing uncommitted can leak in);
#   - install it with `raco pkg install --auto --link --name mdl-racket` into
#     a fresh, empty user package scope (PLTADDONDIR), with PLTCOLLECTS unset,
#     so the collections come only from that install;
#   - acquire the game with `racket -l zork/sources -- fetch` (network). With
#     RELEASE_SMOKE_SOURCES=<an mdlzork checkout> the checkout is copied in
#     first and `fetch` only verifies it offline; that is not the player path,
#     and the script says so.
# install:     `racket -l zork/sources` verifies; `racket -l zork/cli -- --help`
#              exits 0; `(require zork)` loads; a session that quits at once
#              exits 0 with the game's own text.
# persistence: on the fixed clock (250776000, UTC), the command line saves a
#              game into a private --game-save-dir; a fresh command-line
#              process restores it; a fresh `racket` process restores it again
#              through run-zork (the DrRacket library path). Each transcript is
#              compared byte for byte with tests/release-smoke/*.txt, stderr
#              must be empty and every exit status 0.
# The expected transcripts are regression goldens recorded from this runtime
# and reviewed by hand; parity with pinned Confusion for SAVE/RESTORE is the
# M4 C3 evidence (make m4-check), not this test.
#
# Exit status: 0 PASS; 1 FAIL (the failing step and a diff are printed);
# 2 usage. Logs and transcripts: artifacts/release-smoke/<mode>/.
set -u
mode=${1:-}
case "$mode" in install|persistence) ;; *)
  echo "usage: scripts/release_smoke.sh install|persistence" >&2; exit 2;; esac

ROOT=$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel 2>/dev/null) || {
  echo "release-smoke: not inside a git checkout" >&2; exit 2; }
HEAD=$(git -C "$ROOT" rev-parse HEAD) || exit 2
OUT=$ROOT/artifacts/release-smoke/$mode
rm -rf "$OUT"; mkdir -p "$OUT"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/mdl-release-smoke-XXXXXX") || exit 2
cleanup() { chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"; }
trap cleanup EXIT
EPOCH=250776000

fail() { echo "release-smoke: FAIL: $*" >&2; echo "release-smoke: $mode at ${HEAD:0:12}: FAIL" >&2; exit 1; }
log() { echo "release-smoke: $*"; }

# run NAME STDIN-TEXT CMD...: stdout, stderr and status go to $OUT/NAME.*
run() {
  local name=$1 input=$2; shift 2
  printf '%s' "$input" | "$@" > "$OUT/$name.out" 2> "$OUT/$name.err"
  echo $? > "$OUT/$name.status"
}
expect_status() { # NAME WANT
  local got; got=$(cat "$OUT/$1.status")
  [ "$got" = "$2" ] || { sed 's/^/  stderr: /' "$OUT/$1.err" >&2; fail "$1 exited $got, expected $2"; }
}
expect_empty_stderr() {
  [ ! -s "$OUT/$1.err" ] || { sed 's/^/  stderr: /' "$OUT/$1.err" >&2; fail "$1 wrote to stderr"; }
}
expect_golden() { # NAME GOLDEN-FILE
  cmp -s "$GOLDEN/$2" "$OUT/$1.out" || {
    diff -u "$GOLDEN/$2" "$OUT/$1.out" | head -40 >&2
    fail "$1 transcript differs from tests/release-smoke/$2"; }
}

log "$mode at $HEAD"
CLONE=$WORK/mdl-racket
# The expected transcripts are the committed ones, read from the clone.
GOLDEN=$CLONE/tests/release-smoke
git clone --quiet --no-local "$ROOT" "$CLONE" && git -C "$CLONE" checkout --quiet --detach "$HEAD" \
  || fail "cannot clone $ROOT at $HEAD"
unset PLTCOLLECTS PLTCOMPILEDROOTS
export PLTADDONDIR=$WORK/addon
mkdir -p "$PLTADDONDIR"
cd "$CLONE" || fail "no clone"

log "raco pkg install --auto --link --name mdl-racket (fresh PLTADDONDIR)"
raco pkg install --auto --link --name mdl-racket > "$OUT/pkg-install.log" 2>&1 \
  || { tail -20 "$OUT/pkg-install.log" >&2; fail "raco pkg install failed"; }

if [ -n "${RELEASE_SMOKE_SOURCES:-}" ]; then
  log "copying the mdlzork checkout from RELEASE_SMOKE_SOURCES (offline; not the player path)"
  [ -d "$RELEASE_SMOKE_SOURCES/.git" ] || fail "RELEASE_SMOKE_SOURCES is not a git checkout"
  mkdir -p .cache/upstream && cp -a "$RELEASE_SMOKE_SOURCES" .cache/upstream/mdlzork \
    || fail "cannot copy RELEASE_SMOKE_SOURCES"
fi
log "racket -l zork/sources -- fetch"
run fetch "" racket -l zork/sources -- fetch
expect_status fetch 0

if [ "$mode" = install ]; then
  run verify "" racket -l zork/sources
  expect_status verify 0
  grep -q '^Verified 15 pinned game files' "$OUT/verify.out" || fail "verify did not report 15 files"
  run help "" racket -l zork/cli -- --help
  expect_status help 0
  grep -q -- '--game-save-dir' "$OUT/help.out" || fail "--help does not list --game-save-dir"
  run require-zork "" racket -l racket/base -l zork -e '(void run-zork)'
  expect_status require-zork 0
  expect_empty_stderr require-zork
  run quit "quit
y
" racket -l zork/cli -- --fixed-clock "$EPOCH" --no-notice
  expect_status quit 0
  expect_empty_stderr quit
  expect_golden quit quit.txt
  log "install at ${HEAD:0:12}: PASS"
  exit 0
fi

SAVES=$WORK/saves
mkdir -m 700 "$SAVES" || fail "cannot create the save directory"
run save "open mailbox
take leaflet
north
save
quit
y
" racket -l zork/cli -- --game-save-dir "$SAVES" --fixed-clock "$EPOCH" --no-notice
expect_status save 0
expect_empty_stderr save
expect_golden save save.txt
[ -f "$SAVES/zork-game.save" ] || fail "no zork-game.save after save"
[ "$(stat -c %a "$SAVES/zork-game.save")" = 600 ] || fail "zork-game.save is not mode 0600"

RESTORE_INPUT="restore
inventory
quit
y
"
run restore-cli "$RESTORE_INPUT" racket -l zork/cli -- --game-save-dir "$SAVES" --fixed-clock "$EPOCH" --no-notice
expect_status restore-cli 0
expect_empty_stderr restore-cli
expect_golden restore-cli restore.txt

run restore-run-zork "$RESTORE_INPUT" racket -l racket/base -l zork -l mdl/loader -e "
(exit (exit-code-for
       (zork-result-kind
        (run-zork #:game-save-dir \"$SAVES\" #:clock (make-fixed-mdl-clock $EPOCH)
                  #:time-zone 'utc #:notice? #f))))"
expect_status restore-run-zork 0
expect_empty_stderr restore-run-zork
expect_golden restore-run-zork restore.txt
log "persistence at ${HEAD:0:12}: PASS"
exit 0
