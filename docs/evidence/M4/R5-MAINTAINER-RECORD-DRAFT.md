# M4 R5 maintainer record — DRAFT (not an acceptance)

This is a draft prepared for the maintainer's review under ADR-0063. It is
**not** cited by `tests/scenarios/m4-manifest.json` and does not satisfy R5:
its acceptance line is PENDING, two fields are placeholders, and the gate
refuses any file whose name contains "draft". An agent wrote this draft. Only
the maintainer writes the record.

How the maintainer turns it into the record (the gate checks each point):

1. Review the evidence below on the reviewed commit.
2. **Copy** this file to `docs/evidence/M4/R5-MAINTAINER-RECORD.md`. Do not
   rename it: a test requires the draft to remain.
3. In the copy, remove this preamble, set `Maintainer acceptance: ACCEPTED`,
   fill `Accepted by:` and `Date:`, and set `Reviewed commit:` to the
   40-hex SHA of the `main` commit that was reviewed.
4. Set `"maintainer_record": "docs/evidence/M4/R5-MAINTAINER-RECORD.md"` on
   the R5 requirement in `tests/scenarios/m4-manifest.json`.
5. Commit both. Between the reviewed commit and that commit only the
   record, that one manifest value, `README.md` and Markdown files under
   `docs/` may differ, and the tracked tree must be clean.
6. Run `M4_TARGET_TIMEOUT=14400 make m4-accept`. M4 is accepted only if it
   exits 0 with all five terms PASS.

Maintainer acceptance: PENDING
Accepted by: (maintainer)
Date: (YYYY-MM-DD)
Reviewed commit: (40-hex SHA of the reviewed main commit; the technical verification below is for tree ff716cf0b781b6b2406ab268affe222411ea495e, main e09c519a4c4978e9e71f0179f1606e3d744e87ec, plus documentation)
Source pins: mit_zork d94501340842e006791fce0757dc0043b8ec8916; mdlzork (December 1977 reconstruction and Confusion) bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3; pinned mdli SHA-256 6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789; manual transcription 89707367b951ea79bedc71f51ab213886e0f62ce

## Accepted semantic deviations

Each row is a deviation from historical MDL, or from the pinned reference,
that M4 relies on. The ADRs are in [DECISIONS](../../DECISIONS.md).

| Deviation | Decision and evidence | Justification |
|---|---|---|
| The game is the patched December 1977 reconstruction, not an untouched 1977 tree | [PROVENANCE](../../PROVENANCE.md); 13 file hashes in `zork/pinned-game-manifest.rkt` | The original tree lacks melee, primitives and TELL code; the reconstruction supplies later versions and a porting patch. Racket and Confusion run the same pinned files. |
| SAVE is a session record; RESTORE is a strict error outside the Zork adapter | ADR-0048 | No file is written by MDL code. Manual §11.6 continuation semantics are #204. |
| The game's own `save`/`restore` under option A | ADR-0048 and ADR-0061 amendments; decision D2 (2026-11-29, #172); [C3 evidence](C3-PLAYER-PERSISTENCE.md), [native C1](C1-SAVE-RESTORE-NATIVE.md) | Matches pinned Confusion: state at the SAVE call, restoring process's RNG, downtime counted, failed restore leaves the session. Zork-specific; lives in `zork/`. The 1977 20-minute rule is dead code in the pinned game (`77patch.mud`). |
| Host checkpoints by deterministic replay | ADR-0061; [C2 evidence](C2-HOST-CHECKPOINT.md) | A host feature with its own semantics (saved RNG, logical clock). Not MDL SAVE. |
| OPEN is read-only against an allowlist; no MDL file writes | ADR-0055; [HELP/INFO](S10-HELP-INFO.md) | Security boundary. Native writes a startup image and a quit log. |
| REP is inert; a host loop drives the top level | ADR-0049, ADR-0050 | No raw evaluator is exposed. |
| Attached `#DECL`s are not enforced | the #196 amendment; [S16](S16-ATTACHED-DECL.md) | Follows pinned Confusion; the game violates four of its own attached declarations. GDECL, DECL? and positional declarations stay strict. |
| A still-undefined attached TYPE name is unchecked | the #193 amendment; [S14](S14-PRSOBJ-DECL.md) | PRSOBJ is undefined in the 1977 sources. |
| PRINT, PRIN1 and OBLIST trailers follow the manual; error classes A/B/C | ADR-0064; [PRINT](I173-PRINT.md), [HANDLE](I173-HANDLE.md) | Pinned Confusion stubs HANDLER and EVENT, so the manual is the specification there. |
| Representation choices: one SEGMENT representation, the CHARACTER range on CHTYPE, TOP as a storage view, zero-argument MAX, TYPE of compiled functions | ADR-0056 to ADR-0060; [SEMANTICS](../../SEMANTICS.md) | Each follows the manual or records an explicit runtime contract where Confusion differs. |
| Binding primitives take ATOMs only | the #199 ADR | Pinned Confusion rejects STRINGs there. |
| FIX and WORD are the manual's signed 36-bit quantities; RANDOM is a session-owned 36-bit generator | ADR-0011, ADR-0045 | The manual's widths, not the reference build's native width. RANDOM output is checked against pinned Confusion fixtures. |
| Storage accounting and GC are logical (a ledger of manual word counts), not PDP-10 memory | ADR-0044; [DEVIATIONS](../../conformance/DEVIATIONS.md) | The game only needs GC's event and a plausible count. |
| Interrupts: events and handlers are registered and scheduled per session; several predefined sources (IPC, BLOCKED and others) have no real event source | ADR-0043, ADR-0047, the #102 ADR | The game registers handlers it never needs dispatched from an operating system. |
| The clock and time zone are session-owned host inputs; TIME returns a session call count | ADR-0052; #170 | Reproducible transcripts under a fixed clock. |
| QUIT ends the session through a host signal; UNWIND cleanups run for MDL transfers only | ADR-0054, ADR-0051 | The host owns process exit. |
| Where the manual and Confusion differ and the manual was followed: GDECL is enforced, NEWTYPE keeps its declaration Pattern, AND? is eager | ADR-0034, ADR-0033, ADR-0035 | Recorded per case; the game runs under both. |
| Transcript comparison allows exactly two presentation differences from native: D1, the interpreter's own `LISTENING-AT-LEVEL` and FLOAD `"DONE"` lines; D2, the terminal's newline translation | ADR-0050, ADR-0053 | Neither is game text; game text is compared byte for byte. |
| Manual examples that differ or are unsupported (DECL? payload, float and WORD printing, GC and TIME results, SQRT, SETLOC, `%%`, PUT deletion) | [DEVIATIONS](../../conformance/DEVIATIONS.md); the 14 XFAIL fixtures | Issue-linked; none is reached by the game's gated routes. |

## Evidence

**Revisions.** Tested commit `e29675f2fad00528293f0be8a5adfeb93aa98f28`
(head of PR #217); merged as `main`
`e09c519a4c4978e9e71f0179f1606e3d744e87ec`. Both have tree
`ff716cf0b781b6b2406ab268affe222411ea495e`. Results and how they carry
over to the merge commit: [M4-CHECK](M4-CHECK.md), "Final technical
verification". Toolchain: Racket 7.9 BC, Python 3.12.2, GNU Make 4.3;
hosted CI uses Racket 8.10 BC.

**Acceptance command results** (integrating session, on the tested commit,
clean tracked tree):

| Command | Exit | Result |
|---|---:|---|
| `make sources` | 0 | both pins verified, trees clean |
| `make test` | 0 | 5,684 Racket checks; 164 Python tests passed, 1 deselected |
| `make test-historical` | 0 | all pinned-source tests passed |
| `make test-conformance-harness` | 0 | 33 passed |
| `make test-manual` | 0 | 74 PASS, 14 XFAIL, 0 FAIL, 0 XPASS |
| `scripts/inventory_manual.py <manual at 8970736> --check` | 0 | inventory reproduces byte for byte |
| `M3_NATIVE=require make m3-check` | 0 | overall PASS, fresh native capture included |
| `M4_TARGET_TIMEOUT=14400 make m4-check` | 0 | 36 checks PASS; four terms PASS; M4_ACCEPTED NOT YET (per-prefix not part of this target; R5) |
| `M4_TARGET_TIMEOUT=14400 make m4-accept` | 3 | 37 checks PASS including per-prefix (26 scenarios, 947 boots); SCENARIO_PARITY, GAMEPLAY_RELIABILITY (36/36, baseline v3), PLAYABLE, FULL_COMPLETION PASS; M4_ACCEPTED NOT YET with one reason: R5, no maintainer record |

Exit 3 alone is not the evidence. The report was read term by term: every
check has status PASS and exit 0, no check is NOT RUN, `blocking_open` is
empty, all 36 branches are PASS, both completion checks are PASS, and the
only entry under M4_ACCEPTED's reasons is R5.

**Evidence archive.** Reports, logs, configuration, pins and reproduction
notes: branch `evidence/m4-acceptance`, commit
`7db594fd77be410dd9a142beff69edc14320900b`, archive
`m4-acceptance-evidence-2026-11-29.tar.gz`, SHA-256
`8a05c1f84a9572293c1180358fd09e57c5686152ffa624514e6890509d517e24`.

**Gameplay baseline.** Version 3, 36 required branches, approved by the
maintainer on 2026-11-29 ([gameplay-branches.json](gameplay-branches.json),
`baseline_approval`; ADR-0063). Version 1 (23 branches) was approved on
2026-11-26 and version 2 (36) on 2026-11-29. No blocking inventory item is
open; INV-06 was resolved by C3 (#172).

**Coverage and completion.**

- 26 native-parity scenarios, single-run and per-prefix.
- 766 player inputs from a fresh boot reach ASCORE 500 with RAW-SCORE 318,
  all 23 scored objects in the trophy case and no death; the same score is
  reached across two game saves (410 points after input 662; 454 points
  after input 755) in three public-launcher processes. Natural START seed.
  [FULL-COMPLETION](FULL-COMPLETION.md)
- The thief: defeat, chalice, recovery of a deposited treasure
  (`test-m4-thief-recovery`), and the bag drop at his death
  (`test-m4-thief-bag-drop`). In the second route the garlic is **given** to
  the thief, not stolen; the source shows one mechanism for both
  ([FULL-COMPLETION](FULL-COMPLETION.md), "Provenance of the bag's
  contents").
- Player persistence: 15 native-compared cases and the three-process
  session P13. [C3 evidence](C3-PLAYER-PERSISTENCE.md)

**Independent review.**
[INDEPENDENT-REVIEW-2026-11-29](INDEPENDENT-REVIEW-2026-11-29.md). The
Codex review that was asked for could not run (its configured models were
not available to the authenticated account). Two fresh general-purpose
agents reviewed the candidate and then the fixes. Neither is a Codex
review. No BLOCKING finding. HIGH and MEDIUM findings on the acceptance
gate and on one C2 path check were fixed; M6 (the thief's bag drop) was
closed by the new route and baseline v3. The thief bag-drop change itself
(#217, tests and evidence only) was not separately reviewed by an agent.

## Scope and consequences

M4 covers local, single-user play of the pinned December 1977
reconstruction through the public launcher, to its own 500-point maximum
and rank, with the game's own save and restore.

- For the game: behaviour matches pinned Confusion on the recorded routes
  under one fixed boot clock (epoch 250776000 UTC) and its natural seed.
  The 36 branches are a minimum contract, not exhaustive coverage.
- For general MDL programs: the deviations above apply. In particular a
  program that relies on SAVE/RESTORE continuation, file output, attached
  declaration checking or interrupts will not behave as on a PDP-10.
- The game-command adapter acts only for the pinned game's DO-SAVE and
  DO-RESTORE. It does not change the MDL RESTORE primitive.

## Remaining limitations

**Deferred gameplay branches** (not gated; #215 and
[COMPLETION-BRANCH-DISPOSITIONS](COMPLETION-BRANCH-DISPOSITIONS.md)): the
thief's chance appearance, retreat, disarming and thefts from the room,
and his bag falling when a thrown knife frightens him; recovery from
unconsciousness and other combat outcomes; third death, death in a vehicle,
scattered possessions, the cyclops killing the hero; the falls, the barrel
and the reservoir refilling; balloon failure modes and the Volcano View;
SPHIN expiry and the volcano gnome (each compared once with native in an
ungated probe); offscreen lamp countdown; a flame lit inside the gas room;
parser cases beyond the three gated scenarios.

**Outstanding historical language semantics** (epic #177): L0 is
incomplete (#178; 74 PASS and 14 XFAIL on the manual corpus, most manual
constructs untested); manual §11.6 SAVE/RESTORE (#204); explicit EVAL and
environments (#184); locatives (#185); typed FUNCTION literals (#183);
PUTPROP/GETPROP, GET and association lifetime (#179, #186, #187); SQRT
(#182); control characters in printing (#206); STRING literal identity
(#127); CHTYPE to a shadowing NEWTYPE (#129); read-time `%` order (#126);
`..A` (#134); what a `#lang mdl` module prints (#218); coroutines and
interrupts.

**Limitations the maintainer accepted for M4 (2026-11-29):** local
acceptance verification on Racket 7.9 BC; hosted verification on 8.10 BC
without the per-prefix protocol; Racket CS deferred to release readiness;
two general-purpose independent reviews in place of the unavailable Codex
review; no separate agent review of the test-only thief bag-drop change;
the expected conformance failures; the deviations listed above; strict
persistence failure behaviour pending #216; deferred gameplay branches
(#215); outstanding language semantics (#177, #178, #204); local
single-user execution only. This is not acceptance of the complete MDL
language specification, nor readiness for shared or networked execution.

**Operational and security limits.**

- #120: huge constructor lengths abort the Racket VM. No shared or
  networked MDL execution service may be exposed while it is open.
- #216: a host store failure during the game's `save`, and the session
  bounds (100,000 inputs, 16 MiB transcript, 256 save generations), end
  the session. Kept strict for M4 by maintainer decision; a release
  requirement under #214.
- The save directory is trusted to its owner: checksums are integrity, not
  authentication; images carry no runtime provenance. An image saved
  without `--fixed-clock` in one host time zone is refused in another, with
  a launcher diagnostic.
- #181: empty custom-port writes differ on Racket 9.3 CS (DrRacket).
- The acceptance gate guards against drift and mistakes, not against a
  local adversary: untracked files such as `compiled/*.zo`, and `PATH`, are
  outside its checks.
- One fixed boot clock drives every gated route. PDP-10 archival
  equivalence is outside this evaluation.
