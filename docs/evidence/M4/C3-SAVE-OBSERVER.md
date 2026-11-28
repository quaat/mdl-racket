# C3 slice: observe the game SAVE call

Date: 2026-11-28. Local branch `feat/172-game-command-save`, based on the
unmerged C2 host-checkpoint branch and the option A contract amendment. This
slice provides a host-only SAVE-call observation boundary. It does **not**
implement game-command RESTORE, a durable game image, or an M4 acceptance
term. `docs/evidence/M4/C3-FAIL-BEFORE.md` records the direct game route's
expected failure at RESTORE.

## Contract and implementation

The optional `#:save-observer` keyword is forwarded from a loader session or
MDL context to its atom space. After ordinary SAVE validation and the
existing M3 in-session record, the runtime calls the observer with the
lexical compiled caller ATOM (or `#f`) and a detached file-spec copy. It
runs before SAVE returns to the caller and before the save turn's demons.
No MDL value or built-in exposes the callback. The default remains the
ADR-0048 record-only SAVE; RESTORE remains strict and unsupported.

The compiler now supplies the lexical ATOM to the function-scope helper.
Host entry into a different session/context clears that dynamic name.
Interpreted FUNCTION and MACRO bodies clear it because their runtime
representation has no defining ATOM; raw argument evaluation restores the
calling compiled name. This avoids mistaking a nested interpreted SAVE for
the patched DO-SAVE caller. The game adapter must additionally verify the
pinned source, the installed patched definition, and the expected file-spec:
ATOM identity alone does not distinguish a redefined closure.

`tests/save_call_observer_test.rkt` exercises the unchanged pinned game with
fixed epoch 250776000 UTC. At the actual DO-SAVE callback it sees MOVES=8
and lamp CTICK=349; after the turn the lamp CTICK is 348, as C1 P2 predicts.
It also checks startup SAVE-IT, invalid arguments, detached file-spec,
callback failures, nested session isolation, interpreted-body clearing, and
raw argument ownership. `scripts/test_racket.sh` runs it in `make test`.

## Verification and review

The initial test failed because `#:save-observer` did not exist. The nested
session assertion then failed (1/18) until the session boundary reset; the
interpreted-body assertion failed (1/23) until the interpreted entry reset.
After fixes, `raco test tests/save_call_observer_test.rkt` exited **0**, 23
checks passed. The direct game-route test remains expected FAIL at RESTORE
(exit **1**), as recorded separately.

Independent Codex review found two blockers: false attribution through
interpreted calls, and the test missing from the `make test` runner. Both
were fixed. The reviewer independently reran the focused test (exit **0**,
23 passed) and `git diff --check` (exit **0**); final re-review found no
remaining blocker. Its nonblocking finding about ATOM versus closure
identity is documented above and in `docs/SEMANTICS.md`.

The source pins are MIT Zork
`d94501340842e006791fce0757dc0043b8ec8916` and pinned Confusion/game
`bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`; both upstream trees
remained clean. Native executable SHA-256:
`6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`.
The native comparison uses the committed C1 P2 reference; this slice did not
recapture or change a golden file. It adds no game source edit, production
server or file I/O capability, and copies no GPLv3 Confusion code.

Stable-diff commands (all from this worktree with TMPDIR=/tmp and the
worktree PLTCOLLECTS):

| Command | Exit/result |
|---|---|
| `make test` | 0; 5,701 Racket checks, 136 Python passed, 1 deselected |
| `/tmp/c3-make test-historical` | 0; historical probes and 39 Racket checks passed |
| `M3_NATIVE=require MAKE=/tmp/c3-make /tmp/c3-make m3-check` | 0; 7/7 incl. fresh native parity |
| `MAKE=/tmp/c3-make /tmp/c3-make m4-check` | 0 on code commit `1659c7310f760d98ea37d64ae2b75ebe4a5679e8`; 26/26 scenarios, persistence and two launcher sub-checks passed; SCENARIO_PARITY PASS, GAMEPLAY_RELIABILITY NOT YET 20/23, PLAYABLE NOT RUN, FULL_COMPLETION NOT RUN, M4_ACCEPTED NOT YET |
| `raco test tests/game_save_restore_xfail.rkt` | 1; expected strict RESTORE failure |

`/tmp/c3-make` verifies both pinned upstream checkouts by commit, clean
status and remote URL before replacing nested `make sources` calls with a
read-only source check. This avoids writes under `.cache/upstream`.

The next implementation package is the narrow Zork adapter: record a
bounded SAVE-time replay image, validate and reconstruct it in isolation,
then transfer to RDCOM with the restoring process's RNG and current wall
clock, followed by all C1/P11 native-backed and fresh-process tests.
