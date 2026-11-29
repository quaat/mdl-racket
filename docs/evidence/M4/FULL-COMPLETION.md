# December 1977 full completion

The pinned reconstruction has a 500-point maximum and reaches its highest
rank, “Cheater,” at exactly 500. The predecessor README identifies a
separate endgame in the January 1978 game. The December game reaches 500
through its ordinary treasure, room, and shaft rules. Its final `score`
and `quit` report the original rank.
[Pinned reconstruction README](https://github.com/heasm66/mdlzork/blob/bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3/README.md)

## Reproduction

```sh
racket scripts/m4_completion_inventory.rkt > /tmp/completion-source-inventory.json
cmp /tmp/completion-source-inventory.json docs/evidence/M4/completion-source-inventory.json
python3 scripts/probe_thief_recovery_reference.py \
  docs/evidence/M4/thief-recovery-route.json /tmp/thief-recovery-reference.json
python3 scripts/probe_full_completion_reference.py \
  docs/evidence/M4/full-completion-route.json /tmp/full-completion-reference.json
python3 scripts/probe_thief_recovery_reference.py \
  docs/evidence/M4/thief-bag-drop-route.json /tmp/thief-bag-drop-reference.json
make test-m4-thief-recovery
make test-m4-thief-bag-drop
make test-m4-full-completion
make test-m4-full-completion-resume
```

The played source and Confusion pin is
`bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`. The MIT archive pin is
`d94501340842e006791fce0757dc0043b8ec8916`. The pinned native binary
SHA-256 is
`6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`.
Both native capture scripts verify the bytes in the game directory against the
pinned Git blobs and use disposable game copies. The Racket observer
validates every FLOAD input against the checked-in source hashes. The native
captures boot with `<FLOAD "77loadall.mud">` and `<SAVE-IT>`, then process
ordinary player input on a fixed UTC clock. START gets seed 10438660480
from the clock at epoch 250776000. There is no override or seed search.

The 233-command [thief route](thief-recovery-route.json) compares the
[full native game text and 15 checkpoints](thief-recovery-reference.json).
In turn 13 the painting is in the thief's bag. After ordinary retreats,
healing, and sword attacks he is defeated at turn 214. By checkpoint 212
the ROBBER demon had already deposited the painting in the Treasure Room,
so his bag was empty when he died; the bag drop at death is not exercised
on this route (corrected 2026-11-29, independent review M6). The hero
takes the chalice and recovers the painting. Removing
the painting from the case and redepositing it gives scores 116, 109,
116 and 116. The route records zero deaths.

The 223-command [bag-drop route](thief-bag-drop-route.json) covers the
other half (added 2026-11-29). It repeats the first 212 inputs, then the
hero gives the thief the garlic in the Treasure Room, attacks twice, and
the thief dies at input 215 with the garlic in his bag: "His booty
remains." The garlic is on the floor and is taken at 218; the hero's own
dropped sword is taken at 219. The [native reference](thief-bag-drop-reference.json)
holds the full game text and 13 checkpoints (bag contents `(GARLI)` at 213
and 214, empty at 215). Same natural START seed, player commands only.
Two orderings of the added commands were tried natively; both reached the
bag drop and the first is used.

The [full route](full-completion-route.json) uses 766 inputs, including
QUIT confirmation. The [reference](full-completion-reference.json)
retains the complete game transcript, its hash, two matching fresh native
captures, and 60 selected states from a diagnostic twin with identical
game output. Some observations and unsuccessful ordinary commands from
route discovery are retained. They are part of the command and clock
sequence that produced the verified outcome. The Racket checkpoints check
that observation leaves RNG words and draw count, logical storage ledger,
error record and output unchanged. Games are compared from their original
banner onward.

## Score ledger

The [source inventory](completion-source-inventory.json) enumerates the
room definitions, initial object placement and contents, conditional exits,
parser action declarations, and CEVENT definitions. NULEXIT is marked a
placeholder. The following is the source ledger, reconciled against the
full route's final read-only state.

| Source | Points |
|---|---:|
| First visits to BLROO, CELLA, KITCH, LLD2, PASS1, TREAS, TWELL | 115 |
| First acquisition of 23 scored objects | 193 |
| Lit arrival at the lower shaft | 10 |
| RAW-SCORE at quit | **318** |
| 23 scored objects deposited in the trophy case | 182 |
| Death penalty | 0 |
| ASCORE at quit | **500** |

The room visits and acquisitions clear their point fields as defined by
SCORE-ROOM and SCORE-OBJ in `77rooms.mud`. The living room recalculates
case points in `77act1.mud`. The final state is LROOM, DEATHS 0,
LIGHT-SHAFT 0 and the exact 23 scoring object IDs in the case.
The source table sums the maximum. The executed route establishes
reachability of all 500 points.

## Fresh-process completion

Process A plays through the violin deposit at LROOM and saves at 410
points after input 662. Process B boots at epoch 250779725, restores,
finishes the glacier and volcano route, and saves in CELLA at 454 points
after input 755. Process C boots at epoch
250783450, restores the five treasure items in hand, deposits them and
quits at 500. All three subprocesses use the public `--game-save-dir`
launcher with player commands. The native captures exercise the matching
game commands in two independent three-process sequences. Each sequence
verifies an advanced slot after the second save and identical slot
contents before and after the last restore. Native slot hashes may depend
on the disposable directory. The gate compares game transcripts and
checks the Racket SAVE-boundary room, items, score, deaths, lamp state,
and moves against the corresponding ordinary-play native checkpoints,
accounting for the inserted SAVE commands.

## Verification and review

The two direct Racket completion tests and the independent thief regression
passed. Fresh completion reports 500 in 766 moves on `score` and 769 on
`quit`. The resumed game reports 500 on both actions and finishes in
771 moves. Full game output was byte-identical to native in both tests.
The fresh and thief tests passed 1,795 assertions together. The resumed
test passed 56 assertions. The M4 runner unit suite passed 63 tests,
including omitted or failing completion gates and an explicitly failed
thief regression.

Independent Codex review checked source fidelity, native independence and
provenance, session ownership, mutation, control flow, and regression
scope. The reviewer caught a missing content-pin check and a NULEXIT
sentinel exposed as a room edge. Both were fixed and the evidence was
regenerated. The initial full observer test compared opaque RNG snapshot
objects, failing its 60 invariants. Comparing their saved words and draw
counts made those assertions correctly measure mutation. The reviewer
reported no remaining blocker. The continuous run samples selected
read boundaries. Native resume evidence retains transcripts and slot hashes.
[Branch dispositions](COMPLETION-BRANCH-DISPOSITIONS.md)

A disposable integration checkout tested the merged PR #180 infrastructure
against the candidate runtime. The conformance harness passed all 33 tests.
The manual corpus passed 74 examples and recorded the same 14 expected
failures, with zero failures or unexpected passes. The scratch merge
resolved README and STATUS overlaps and preserved the old conformance
review commits as ancestors. Its runtime and gameplay fixture tree matches
the candidate byte for byte. The exact commit of this integration preview
was `0521baacdb754e445917316245aa05acfebc683f`.

A fixture mutation in that disposable checkout removed the torch and
changed the last checkpoint and both score lines to 499, with a recomputed
stdout digest. `raco test tests/historical_full_completion_test.rkt` exited
1 and reported both turn 766 state differences and the transcript mismatch
at character 83935. The golden stayed intact in the reviewed branch.
