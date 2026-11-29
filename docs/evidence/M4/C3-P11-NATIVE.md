# C3 P11: restore after death and resurrection

Date: 2026-11-27. This completes the missing P11 native probe from
[`C1-SAVE-RESTORE-NATIVE.md`](C1-SAVE-RESTORE-NATIVE.md) for #172. It is
reference evidence for the approved option A game-command contract, not a
Racket implementation or a passing game-command gate.

## Provenance and protocol

- Pinned reconstructed game and Confusion: `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`;
  pinned executable SHA-256 before and after:
  `6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`.
- Historical MIT Zork pin in `sources.lock.json`:
  `d94501340842e006791fce0757dc0043b8ec8916`. The active game and
  interpreter are the patched Confusion tree, not an edited historical game.
- Fixed epoch 250776000 (1977-12-12 12:00 UTC), microseconds 0. START
  produced its natural seed; the probe did not seed RANDOM, inject state or
  choose an outcome. Input is the commands in
  [`c3-p11-cases.json`](c3-p11-cases.json), entered through the game parser.
- Four native processes: two transcript repetitions and two diagnostic
  twins. Each ran in its own disposable copy of the game directory under
  `$TMPDIR`; only one process ran at a time. The shipped SAVEFILE/ZORK.SAVE
  was removed from each copy. The twin wraps READSTRING and RANDOM but
  returns their original values. Marker-stripped game output was identical
  to the transcript output. All four exited 0; both transcript runs were
  byte-identical, as were both diagnostic runs. The native SAVE image bytes
  differed between repetitions, as in C1.
- The driver checked the upstream tree and executable before and after and
  reported both unchanged. It never ran in an upstream checkout. Its four
  disposable game copies and shim directory were removed after recording.

Command:

```sh
TMPDIR=/tmp /usr/local/bin/python3.12 -I docs/evidence/M4/c1_save_restore_probe.py \
  docs/evidence/M4/c3-p11-cases.json \
  docs/evidence/M4/c3-p11-reference.json \
  --cache /home/thomas/project/racket/mdl-racket-zork-harness/.cache \
  --shim-src scripts/reference/fixed_time.c
```

Exit **0**. The raw transcript, stderr, checkpoints, RANDOM observations,
changed-file manifest, per-run hashes and determinism checks are retained
in [`c3-p11-reference.json`](c3-p11-reference.json). Like C1, Confusion
prints `Error: Unexpected EOF` on stderr after the final input; this is its
normal pipe-mode ending and its process exit is 0.

## Result

The player takes the sack, bottle and sword, saves in the living room,
walks into the dark attic, is killed by a grue, answers `y` to the game's
resurrection question, and then types `restore`. This is the actual game
death and resurrection path. The diagnostic twin records:

| Boundary | MOVES | HERE | RAW-SCORE | DEATHS | Inventory evidence |
|---|---:|---|---:|---:|---|
| After `save`, before `east` | 9 | LROOM | 10 | 0 | Sword, bottle and sack were carried before saving |
| After grue death, at the resurrection question | 12 | ATTIC | 0 | 1 | JIGS-UP has run |
| After `y`, before `restore` | 14 | FORE1 | 0 | 1 | `inventory`: empty handed; objects scattered |
| After `restore`, at the next RDCOM prompt | 9 | LROOM | 10 | 0 | `inventory`: sword, bottle with water, sandwich bag |

The successful restore prints `Restored.` once, then the living room's
full description and the command prompt. No second `Saving.` appears.
`score` after restore reports 10 of 500 points in 10 moves. These results
show that death, the score penalty, resurrection and inventory scattering
are all undone, while the saved **SAVE-time** MOVES count survives. The
game continues through RDCOM for `score`, `inventory` and `look`.

The fixed clock has no elapsed time between save and restore. No
`It's too soon.` appears, which is consistent with the active replacement
DO-RESTORE in `77patch.mud:13`; the historical 20-minute restriction in
`77rooms.mud:404–436` is dormant in this pinned run. C1 P5 independently
covers downtime, and C1 P1g covers restoring-process RNG. P11 does not
by itself prove either of those contracts.

This capture adds 76 KiB of reference data, below ADR-0065's 64 MiB soft
corpus budget. It introduces no executable service, production file access
or GPLv3 source copy into the MIT-0 runtime. Next: use this exact route as a
failing-before Racket game-command regression, then implement and review
the Zork-layer adapter under ADR-0048/0061. INV-06 and #172 remain open.
