# C3 player persistence and the PLAYABLE gate

Date 2026-11-29. This local package extends the [RESTORE activation
prototype](C3-ACTIVATION.md) at `c06fd778868df4546276019443a479498e4905fd`.
Option A is the approved game-command compatibility contract.

The public launcher enables the game's commands with
`--game-save-dir DIR`, an existing mode 0700 directory outside the
source tree. The fixed slot is `zork-game.save`. The SAVE call records
its state before turn demons. RESTORE checks the image in an isolated
session, then re-enters RDCOM with the restoring process's RNG, wall
clock and timezone. A missing or damaged image returns through the
current game. Unexpected source or interpreter failures remain strict.

A SAVE after RESTORE writes a bounded history envelope. Each marker
records where the preceding replay had reached the original SAVE call.
It also records the natural START seed and the draw count of the process
that continued there. The writer verifies this origin against the actual
process RNG. Replay derives the continuation from those values and
executes the final SAVE boundary check against the transcript, clock,
state and RNG. There is no serialized executable code or direct game
object mutation. Unwrapped game images are still accepted. Host prompt
checkpoints and their logical clock rules use the separate C2 path.

## P13 three-process native comparison

The first process saves north of the house, then quits. The second boots
and restores that image, enters the kitchen, saves and quits. The third
boots and restores the kitchen image, runs `score`, then quits. The
first process quits at 0 of 500 in 3 moves. The second quits at 10 of 500
in 7 moves. The third reports 10 of 500 in 7 moves on `score` and in
8 moves on `quit`. The test checks the first image at NHOUS/MOVES 2,
the second at KITCH/MOVES 6, and that the last restore
leaves the second image unchanged. All three Racket runs use the public
command line and player input from the native reference.

The [case](c3-p13-cases.json) and [reference](c3-p13-reference.json) record
two native transcript repetitions and two diagnostic twins. All twelve
native processes exited 0. Transcript repetitions and stripped twins
matched. Pin `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`, MIT pin
`d94501340842e006791fce0757dc0043b8ec8916`, Confusion executable SHA-256
`6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`.
The three epochs were 250776000, 250779725 and 250783450, with UTC and
natural START seeding. Native execution ran from disposable copies. The
interpreter and upstream tree hashes matched before and after, and the
temporary copies and shim were removed. The reference adds 100 KiB.

Run from a checkout with the pinned sources and Confusion already built:

```sh
python3 -I docs/evidence/M4/c1_save_restore_probe.py \
  docs/evidence/M4/c3-p13-cases.json OUTPUT.json \
  --cache "$PWD/.cache" --shim-src "$PWD/scripts/reference/fixed_time.c"
make test-m4-playable-session
make test-m4-game-persistence
```

## Review and limits

Independent Codex review checked earlier-image compatibility, natural
RNG provenance, state mutation, interpreter identity, control flow,
store and process isolation, and native P13. It found an input byte
accounting regression and missing make targets. UTF-8 accounting and
explicit targets now address both. It found no further blocking issue.

The image records source hashes and verifies replay behavior across
runtime versions. Its runtime commit field is informational and defaults
to `unknown`. Gate reports identify the tested repository commit.
Cross-zone resave and randomized combat after a second restore are
outside P13's evidence. An image recorded with local time needs the
original local timezone for replay verification. The host owns the save
directory and its parent. Issue #120 remains mandatory before any
exposed multi-session service. No Confusion source is incorporated.

## Local gate results

The SAVE-after-RESTORE regression first exited 1 at the prototype's
unsupported second SAVE. The continued history then passed, including a
resealed image that moved the previous SAVE marker, which was refused.
The corruption test checks that the failed RESTORE returns to the current
game and leaves the on-disk slot intact.

- `make -o sources test-m4-playable-session` exited 0. P13 passed all
  29 assertions in the isolated build.
- `make -o sources test-m4-game-persistence` exited 0. Fifteen native
  cases passed 73 assertions, followed by 42 focused assertions. The
  native cases include save-turn lamp timing, wounds and death,
  dark/BRIEF/SUPERBRIEF descriptions, boat and river continuation,
  restoring-process RNG, downtime, repeated restore, orphan input,
  resurrection and a new local timezone.
- The new M4 term tests failed before the runner could execute declared
  gates. They now check that a skipped or failed PLAYABLE gate cannot
  pass, and that both distinct completion checks must pass before the
  FULL_COMPLETION term can pass. The full-game targets still require
  the genuine 500-point playthroughs.

The local branch can exercise the three existing save branches in
baseline v1. INV-06 remains open pending integration and acceptance.

## Complete branch regression

Code commit `d5f4b795d2074ccd8a795a831232677e166efc4d` was tested sequentially
using Racket 7.9. The local offline Make wrapper validates the commit,
configured remote and clean tracked files of both source pins before running
source-dependent targets. The pinned Confusion executable was already built.

| Command | Exit | Result |
|---|---|---|
| `make test` | 0 | 5,684 Racket checks and 140 Python tests passed, 1 deselected |
| `make test-historical` | 0 | Pinned historical suites passed, including 43 observer checks, 21 image and reconstruction checks, and 21 activation and history checks |
| `M3_NATIVE=require make m3-check` | 0 | 7/7, including fresh native transcript parity |
| `make m4-check` | 0 | All 26 scenarios, both persistence checks, both launcher sub-checks and PLAYABLE passed |

The five terms on this commit were **SCENARIO_PARITY PASS**,
**GAMEPLAY_RELIABILITY NOT YET** (23 of 23, baseline v1, INV-06 open),
**PLAYABLE PASS**, **FULL_COMPLETION NOT RUN**, and **M4_ACCEPTED NOT YET**.
Mainline remains `98ed6c44899836602dea2e31a9de3d52bebf6c39`. Hosted CI and
integration are pending. #172 and INV-06 remain open. The gate used the
approved Option A behavior. Authentic MDL continuation remains #204.
