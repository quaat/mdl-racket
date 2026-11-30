# `make m4-check`: the M4 acceptance-term report (Phase 7 of epic #163)

Date: 2026-11-25. Branch `feat/m4-check` from `main` 513272f.
Gate label: **technical check scaffold; a local branch result. Not a
mainline acceptance, and not a PLAYABLE, FULL_COMPLETION or M4 claim.**

## What was added

- `scripts/m4_check.py` and the Makefile target `m4-check`
  (`M4_CHECK_ARGS` passes options). Rules, statuses, options and exit policy
  are in [TESTING](../../TESTING.md) ("M4 acceptance-term check"); the
  decision record is ADR-0063 (proposed).
- [`tests/scenarios/m4-manifest.json`](../../../tests/scenarios/m4-manifest.json):
  the single declared list of checks (11 scenarios, 1 persistence check, 2
  PLAYABLE sub-checks), the PLAYABLE gaps, the FULL_COMPLETION reason, the M4
  PLAN requirements, and the scenario JSON files excluded with a reason.
- [`gameplay-branches.json`](gameplay-branches.json): 23 required branches in
  the epic's six categories (PROVISIONAL list), the checks covering each, and
  the blocking inventory items INV-06 and INV-07 (open).
- `tests/test_m4_check.py` (30 tests, in `make test-python`): term rules on
  fake results and completeness of the real manifests.
- CI (`.github/workflows/reference.yml`): the twelve per-scenario steps
  (eleven scenarios plus replay persistence) are replaced by one `make
  m4-check` step that runs the same targets in the same order, so the job
  does no more work. It skips `test-m3-session` and `test-m3-launcher`, which
  earlier steps of the job already run; those two appear NOT RUN in the CI
  report. Per-target logs are uploaded (`artifacts/m4-check/`), and a failing
  target's last 40 log lines are printed in the step output. Not yet observed
  in CI: no push or PR was made from this branch.

No runtime file was changed.

## Provenance

| Item | Value |
|---|---|
| Commit run | `013af376e3f8f8033b13f8da08b69bcdbb58d938` (`feat/m4-check`; worktree clean for tracked files) |
| Base | `main` 513272f |
| Upstream (`sources.lock.json`) | `mdlzork` bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3; `mit_zork` d94501340842e006791fce0757dc0043b8ec8916 |
| Racket | `Welcome to Racket v7.9 [bc].` |
| Python | 3.9.2 |
| mdli sha256 (provenance only; the scenario targets compare with committed native captures and do not run mdli) | `6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789` |
| Manifest sha256 | `m4-manifest.json` 5dacbb76…9817; `gameplay-branches.json` 563898c4…e8ca |
| Clock / RNG | fixed session clock 250776000 (1977-12-12 12:00 UTC), seed 10438660480, for every scenario |

## Commands and exit statuses

Environment: `PLTCOLLECTS=":$PWD" TMPDIR=/tmp
PYTHONPATH=$PWD/.sandbox-pydeps/lib`, `PYTHON=/usr/bin/python3`. The commands
ran one at a time, outside the sandbox (Racket needs it).

| Command | Exit | Notes |
|---|---|---|
| `python3 -m pytest -q tests/test_m4_check.py` | 0 | 30 passed |
| `make test` | 0 | 4909 Racket tests passed; pytest 104 passed, 1 deselected (native) |
| `make m4-check` (default) at 013af37 | **0** | 15 checks, 385.3 s total; table below |
| `make m4-check` (default) at 17a4805 + uncommitted docs/CI edits | 0 | same terms; an earlier run, dirty tree |
| `m4_check.py --scenarios-only --require-accepted --skip <all 11 scenarios>` | **3** | policy demo: SCENARIO_PARITY NOT RUN, M4_ACCEPTED NOT YET, nothing FAIL |
| the same without `--require-accepted`, with an extra `tests/scenarios/zz-unlisted.json` (removed afterwards) | **1** | manifest completeness FAIL, so SCENARIO_PARITY FAIL |
| `git diff --check` | 0 | |

Not run: `--per-prefix` (`make m4-scenarios-per-prefix`; about 27 minutes on
this machine for the ten pre-S10 scenarios: 1608.9 s per SINGLE-RUN-RUNNER.md).

## Per-check results (`make m4-check` at 013af37)

| Kind | Target | Status | Exit | Time (s) |
|---|---|---|---|---|
| prerequisite | `sources` | PASS | 0 | 0.1 |
| scenario | `test-m4-house-cellar` | PASS | 0 | 45.5 |
| scenario | `test-m4-mailbox-drop` | PASS | 0 | 11.4 |
| scenario | `test-m4-orphan-prompt` | PASS | 0 | 11.8 |
| scenario | `test-m4-top-parser` | PASS | 0 | 11.8 |
| scenario | `test-m4-sword-glow` | PASS | 0 | 16.7 |
| scenario | `test-m4-troll-combat` | PASS | 0 | 11.6 |
| scenario | `test-m4-parser-ambiguity` | PASS | 0 | 6.5 |
| scenario | `test-m4-cyclops-room` | PASS | 0 | 6.6 |
| scenario | `test-m4-mirror-bat` | PASS | 0 | 11.9 |
| scenario | `test-m4-strange-passage` | PASS | 0 | 6.2 |
| scenario | `test-m4-help-info` | PASS | 0 | 6.1 |
| persistence | `test-m4-replay-persistence` | PASS | 0 | 173.6 |
| playable | `test-m3-session` | PASS | 0 | 23.0 |
| playable | `test-m3-launcher` | PASS | 0 | 42.5 |

Each scenario log shows the runner's per-turn lines ("output and checkpoint
at READSTRING entry k equal the reference") and its final summary, so these
are real game runs, not skips.

## Acceptance terms (output of that run)

| Term | Status | Scope / reasons |
|---|---|---|
| SCENARIO_PARITY | **PASS** | 11 scenarios, each under one fixed clock and seed (250776000, UTC); per scenario, not gameplay coverage |
| GAMEPLAY_RELIABILITY | **NOT YET** | 9 of 23 required branches have a covering check (all passed). 14 have none: combat.hero-wounded, combat.hero-staggered-or-unconscious, combat.thief, death.resurrection-accepted, death.resurrection-refused-quit, death.killed-in-combat, timers.lamp-burnout, timers.cure-clock-recovery, timers.other-clock-events, objects.puzzles-beyond-the-house, scoring.treasure-deposit, save.game-save-command, save.game-restore-command, save.player-facing-resume. Open blocking inventory items: INV-06, INV-07. The branch list is PROVISIONAL |
| PLAYABLE | NOT RUN | no PLAYABLE gate. Sub-checks run and passed. Missing: a declared PLAYABLE gate; player-facing save and resume (WP4.7), with the game's own RESTORE strict (INV-06); the full playthrough (Phase 6) |
| FULL_COMPLETION | NOT RUN | no complete-game run (Phase 6) |
| M4_ACCEPTED | **NOT YET** | unmet: R2 (GAMEPLAY_RELIABILITY NOT YET), R3 (PLAYABLE NOT RUN), R4 (FULL_COMPLETION NOT RUN), R5 "accepted exceptions are source-justified" (no maintainer record) |

Exit 0 under the policy (no FAIL; NOT RUN and NOT YET allowed). With
`--require-accepted` the same results would exit 3.

## Conservative readings that need a maintainer decision

1. **The required-branch list** (`gameplay-branches.json`) is this slice's
   reading of the epic's six categories, PLAN's "Build" line and the
   inventory's unexercised areas. It is labelled PROVISIONAL. Discovery runs
   (failure inventory F3, F12, F13: save text, death with resurrection, death
   with refusal) match native but are not gated checks, so they do not count.
   Promoting F12/F13 to scenario targets would cover two death branches.
2. **Coverage is partial by nature**: a branch counts as covered when one
   gated scenario exercises it under the fixed clock and seed. It does not
   mean every variant of the branch is covered.
3. **PLAYABLE** stays NOT RUN until a PLAYABLE gate is declared, even if
   every sub-check passes.
4. **M4_ACCEPTED** needs a committed maintainer record for the manual PLAN
   requirement R5 (`maintainer_record` in the manifest).
5. **Issue numbers** #172 (INV-06) and #173 (INV-07) come from the
   orchestrator brief. GAMEPLAY-FAILURE-INVENTORY.md still says "to create".
   They could not be checked here because `gh` is not authenticated.

### Maintainer decisions (2026-11-26)

The readings above are decided (ADR-0063 amendment):

1. The 23-branch list is approved unchanged as the initial required baseline
   (`list_status` APPROVED, `baseline_version` 1, `baseline_history`). It is
   a minimum contract; later additions are versioned. `m4_check.py` now
   refuses GAMEPLAY_RELIABILITY PASS for a list that is not APPROVED.
2. `combat.thief` is covered by thief-robbery and thief-fight together; the
   thief behaviour neither covers is in `full_completion_backlog`.
3. PLAYABLE and FULL_COMPLETION have approved definitions (a reproducible
   save/terminate/restore/continue/quit session; the real 500-point game),
   recorded in the manifest. Both stay NOT RUN until their gates exist.
4. R5 is a committed maintainer record; `m4_check.py` checks its form
   (`maintainer_record_policy`). A draft for the maintainer is
   `R5-MAINTAINER-RECORD-DRAFT.md`; it is not cited and does not count.
5. Exit policy 0/1/3 approved. `make m4-accept` is the final gate
   (`--require-accepted --per-prefix`); `make m4-check` is the PR regression
   gate. Both print the regression result and the milestone acceptance as
   two separately labelled results on the final console line, and as two
   JSON fields (`regression_result`, `milestone_acceptance`).
7. Hardened after an independent review of PR #205: M4_ACCEPTED also needs
   the per-prefix protocol to have run and passed and every declared check
   to have run (so only a full `make m4-accept` can give PASS); R5 can never
   be satisfied by a term; the record is checked as rendered (fenced code
   and HTML comments ignored), with exactly one value per field, no
   placeholders, a valid date, non-empty sections, the `sources.lock.json`
   commits named, git-tracked, and its reviewed commit an ancestor of the
   checked commit; a file named as a draft never counts; and
   `baseline_version` must match the last `baseline_history` entry.

**Verification of this change (branch `docs/m4-decisions`).** `make test`
exit 0 (raco 5321 passed; pytest 112 passed, 1 deselected) and
`make m4-check` exit 0 at c02628f (SCENARIO_PARITY PASS 26;
GAMEPLAY_RELIABILITY NOT YET, 20 of 23, "branch list APPROVED (baseline
v1)", INV-06 and INV-07 open; PLAYABLE and FULL_COMPLETION NOT RUN;
M4_ACCEPTED NOT YET; final line "regression result OK ...; milestone
acceptance M4_ACCEPTED NOT YET"). The review fixes after it are covered by
`tests/test_m4_check.py` (62 with the corpus tests) and re-run as recorded
in the PR.
6. #172 and #173 are decided (ADR-0048 and ADR-0061 amendments; ADR-0064);
   INV-06 and INV-07 stay open blockers until implemented.

## Security and licensing

There is no runtime change, and no network service or evaluator is exposed.
The check only runs existing make targets in the repository. Logs and the
report go to the gitignored `artifacts/m4-check/`. All new files are
original MIT-0 code and data; nothing was taken from Confusion.

## Next actionable task

(As of 2026-11-25; done.) Superseded by the approved order of 2026-11-26
in [PLAN](../../PLAN.md) M4: PRINT and error handling (#173), then
player-facing persistence (#172), then the PLAYABLE gate and the full
playthrough.

## Baseline v2 and the completion checks (2026-11-29)

The baseline now requires 36 branches. All 23 v1 requirements remain.
The thief-recovery target provides continuous native transcript and
checkpoint evidence for five new requirements. Eight further branches
cite the continuous 500-point route with native checkpoints. The
uninterrupted and fresh-process resume targets must both pass for
FULL_COMPLETION. Final acceptance continues to run the per-prefix
protocol for the existing 26 scenarios. [Completion evidence](FULL-COMPLETION.md)

## Baseline v2 approval and version-bound approval (2026-11-29)

The maintainer approved baseline version 2 (36 required branches: the 23
of version 1 and the 13 added by Phase D) on 2026-11-29, decision D3
(ADR-0063 amendment). Before this change the gate read only the first
word of `list_status`, so version 2 inherited version 1's approval text
and printed "branch list APPROVED (baseline v2)" before the maintainer had
reviewed it. `gameplay-branches.json` now has a `baseline_approval`
record bound to the baseline version, the required-branch count and the
SHA-256 of the required branch ids with their covering checks. `m4_check.py` reports the list
as NOT APPROVED, and GAMEPLAY_RELIABILITY as NOT YET, when any of these
differ. `tests/test_m4_check.py` covers a bumped version, an added
branch whose check passes, a removed or renamed branch, a malformed
record, and the real list extended to a hypothetical version 3. The
approval covers the declared minimum contract only. It is not exhaustive
gameplay coverage.

## Baseline v3: the thief's bag drop (2026-11-29)

Baseline version 3 keeps the 36 branch ids. `thief.stolen-objects-released`
gains the required check `test-m4-thief-bag-drop` (the thief dies while
carrying loot), because the thief-recovery route reaches his death with an
empty bag (independent review, finding M6). The maintainer approved
version 3 on 2026-11-29; the `baseline_approval` record names it. The new
check is declared under `gameplay_regressions` in the manifest and runs in
`make m4-check`. Observed on the branch that added it: `raco test
tests/historical_thief_bag_drop_test.rkt` exit 0, 345 checks, the game
text byte-identical to the native capture; a reference altered at
checkpoint 214 makes it exit 1.

## Final technical verification (2026-11-29)

**Revisions.**

| | Commit | Tree |
|---|---|---|
| Tested (head of PR #217) | `e29675f2fad00528293f0be8a5adfeb93aa98f28` | `ff716cf0b781b6b2406ab268affe222411ea495e` |
| Merged (`main`, merge of #217) | `e09c519a4c4978e9e71f0179f1606e3d744e87ec` | `ff716cf0b781b6b2406ab268affe222411ea495e` |

The merge commit's parents are `47d4c0e` (main) and `e29675f`. The two
trees are the same object, `git diff e29675f e09c519` is empty, the source
pins and the toolchain are the same, and the run used no input that
depends on the commit id. The run on `e29675f` is therefore evidence for
the merged tree. It was **not** repeated on the merge commit, by the
maintainer's instruction not to repeat an identical expensive run. The
report itself names `e29675f`, not `e09c519`.

**Configuration.** Racket 7.9 BC; Python 3.12.2; GNU Make 4.3; clean
tracked tree before and after; `sources.lock.json`: MIT Zork
`d94501340842e006791fce0757dc0043b8ec8916`, mdlzork
`bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`; pinned `mdli` SHA-256
`6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`; manual transcription
`89707367b951ea79bedc71f51ab213886e0f62ce`; boot clock 250776000 UTC;
`M4_TARGET_TIMEOUT=14400`; one job at a time. `m4_check.py` ran its targets
with plain `make` and without the inherited `MAKEFLAGS`, `MFLAGS`,
`MAKEOVERRIDES` and `MAKELEVEL` (recorded in the report). Hosted CI on
`e29675f` (Racket 8.10 BC) passed: smoke, conformance and native reference
run 46280792517.

**Commands and results** (integrating session, in this order):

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

**The five terms** (from `artifacts/m4-accept/m4-check.json`, generated
2026-11-29T18:43:54.043546+00:00, SHA-256
`7571ffe5059797c79c3c867547277a86a24a9923aa924193384e27b29d642297`):

| Term | Status | Scope and reasons |
|---|---|---|
| SCENARIO_PARITY | PASS | 26 scenarios, single-run and per-prefix, fixed clock and seed |
| GAMEPLAY_RELIABILITY | PASS | 36 of 36 required branches have a covering check that ran and passed; branch list APPROVED (baseline v3); no open blocking item |
| PLAYABLE | PASS | player session check `test-m4-playable-session` |
| FULL_COMPLETION | PASS | `test-m4-full-completion` PASS and `test-m4-full-completion-resume` PASS |
| M4_ACCEPTED | NOT YET | one reason: "R5-accepted-exceptions-justified … (no maintainer record)" |

**Every check of the acceptance run:**

| Kind | Target | Status | Exit | Seconds |
|---|---|---|---:|---:|
| prerequisite | `sources` | PASS | 0 | 0.1 |
| scenario | `test-m4-house-cellar` | PASS | 0 | 45.2 |
| scenario | `test-m4-mailbox-drop` | PASS | 0 | 11.9 |
| scenario | `test-m4-orphan-prompt` | PASS | 0 | 11.4 |
| scenario | `test-m4-top-parser` | PASS | 0 | 11.9 |
| scenario | `test-m4-sword-glow` | PASS | 0 | 17.2 |
| scenario | `test-m4-troll-combat` | PASS | 0 | 11.6 |
| scenario | `test-m4-parser-ambiguity` | PASS | 0 | 6.2 |
| scenario | `test-m4-cyclops-room` | PASS | 0 | 6.6 |
| scenario | `test-m4-mirror-bat` | PASS | 0 | 12.2 |
| scenario | `test-m4-strange-passage` | PASS | 0 | 6.2 |
| scenario | `test-m4-help-info` | PASS | 0 | 6.0 |
| scenario | `test-m4-grue-resurrection` | PASS | 0 | 12.0 |
| scenario | `test-m4-grue-refusal` | PASS | 0 | 17.0 |
| scenario | `test-m4-troll-death` | PASS | 0 | 11.8 |
| scenario | `test-m4-treasure-deposit` | PASS | 0 | 11.7 |
| scenario | `test-m4-thief-robbery` | PASS | 0 | 126.3 |
| scenario | `test-m4-cure-recovery` | PASS | 0 | 6.3 |
| scenario | `test-m4-lamp-burnout` | PASS | 0 | 7.1 |
| scenario | `test-m4-match-clock` | PASS | 0 | 6.5 |
| scenario | `test-m4-boat-river` | PASS | 0 | 24.3 |
| scenario | `test-m4-dam-sluice` | PASS | 0 | 6.5 |
| scenario | `test-m4-maint-leak` | PASS | 0 | 6.5 |
| scenario | `test-m4-coal-machine` | PASS | 0 | 31.3 |
| scenario | `test-m4-gas-room` | PASS | 0 | 30.6 |
| scenario | `test-m4-balloon-ledge` | PASS | 0 | 30.9 |
| scenario | `test-m4-thief-fight` | PASS | 0 | 17.7 |
| per-prefix | `m4-scenarios-per-prefix` | PASS | 0 | 6687.2 |
| gameplay | `test-m4-thief-recovery` | PASS | 0 | 8.8 |
| gameplay | `test-m4-thief-bag-drop` | PASS | 0 | 8.7 |
| persistence | `test-m4-game-persistence` | PASS | 0 | 334.6 |
| persistence | `test-m4-replay-persistence` | PASS | 0 | 239.8 |
| playable | `test-m3-session` | PASS | 0 | 23.5 |
| playable | `test-m3-launcher` | PASS | 0 | 45.1 |
| playable-gate | `test-m4-playable-session` | PASS | 0 | 31.5 |
| completion | `test-m4-full-completion` | PASS | 0 | 13.2 |
| completion | `test-m4-full-completion-resume` | PASS | 0 | 51.8 |

Assertion counts in the same run: thief recovery 379, thief bag drop 345,
uninterrupted completion 1,416, resumed completion 56, playable session 29.
The per-prefix protocol reported "all turns match the reference" for each
of the 26 scenarios, 947 boots in total, with no divergence.

**What this establishes, item by item.**

| Requirement | Result |
|---|---|
| SCENARIO_PARITY | PASS |
| GAMEPLAY_RELIABILITY | PASS, 36 of 36 branches under baseline v3 |
| PLAYABLE | PASS |
| FULL_COMPLETION | PASS |
| Uninterrupted 500-point completion | PASS (`test-m4-full-completion`) |
| Resumed 500-point completion | PASS (`test-m4-full-completion-resume`) |
| Complete per-prefix verification | PASS, 26 scenarios, 947 boots |
| Blocking inventory items | none open |
| Conformance | 74 PASS, 14 XFAIL (expected, issue-linked), 0 FAIL, 0 XPASS; harness 33 passed |
| Remaining unmet acceptance requirement | R5 only |

**Not established here.** Milestone acceptance: that needs the maintainer's
committed R5 record and `make m4-accept` exit 0 on that revision. The run
was on Racket 7.9 BC; hosted CI covers 8.10 BC without the per-prefix
protocol; Racket CS is untested (#214).

**Evidence archive.** The complete reports, logs, execution configuration,
source pins and reproduction notes of this run, with the two earlier runs
it refers to, are kept outside the source history on the orphan branch
[`evidence/m4-acceptance`](https://github.com/quaat/mdl-racket/tree/evidence/m4-acceptance),
commit `7db594fd77be410dd9a142beff69edc14320900b`:
`m4-acceptance-evidence-2026-11-29.tar.gz`, SHA-256
`8a05c1f84a9572293c1180358fd09e57c5686152ffa624514e6890509d517e24`, with a
`SHA256SUMS` covering the archive and each of its 192 files, a README with
the reproduction commands, and the acceptance report itself as
`m4-accept-e29675f-m4-check.json`. Paths inside the logs are those of the
machine that ran them.

**Accepted limitations (maintainer, 2026-11-29).** Local acceptance
verification on Racket 7.9 BC; hosted verification on 8.10 BC without the
per-prefix protocol; Racket CS deferred to release readiness; two
general-purpose independent reviews in place of the unavailable Codex
review; no separate agent review of the test-only thief bag-drop change;
the documented expected conformance failures; the documented deviations
from historical MDL; strict persistence failure behaviour pending #216;
deferred gameplay branches under #215; outstanding language semantics under
#177, #178 and #204; local single-user execution only. Accepting these for
M4 is not acceptance of the complete MDL language specification, nor
readiness for shared or networked execution.

**After acceptance.** How later release-readiness changes are requalified
against the revision-bound acceptance, with the M4 record preserved, is in
[POST-M4-PLAN](../../POST-M4-PLAN.md), "Requalifying later changes".

**Earlier runs, for the record.** The authoring session's `make m4-accept`
on its candidate `71502b3` exited 3 with all checks and per-prefix passing;
its unmet items were INV-06 (then listed open) and R5. On `main` `47d4c0e`
the integrating session ran every command above except `make m4-accept`,
all exit 0, with the four terms PASS under baseline v2; the acceptance run
there was stopped on purpose when the thief bag-drop work superseded it.

## Formal acceptance (2026-11-30)

| | Commit | Tree |
|---|---|---|
| Reviewed by the maintainer | `d63489884e7cb05284b5c05f3c7915b318133b8e` | `2b5cd84254486576d5a5b3967538ec643e04cfc0` |
| Accepted (record committed) | `523f2e5c610fb9eef251af7c302af41a028786ab` | `6feae54ba56831cbaf00e185b83f865f2cf2b511` |

Between the two: `docs/evidence/M4/R5-MAINTAINER-RECORD.md` added and the
R5 `maintainer_record` value set in `tests/scenarios/m4-manifest.json`
(commits `027f031` and `523f2e5`, both by the maintainer). Nothing else.
The first of those commits held only the record's header fields; the gate's
validator refused it before any run, and the maintainer completed the record
in the second.

**Command.** `M4_TARGET_TIMEOUT=14400 make m4-accept`, in a clean, isolated
worktree at `523f2e5` with the pinned sources; Racket 7.9 BC, Python 3.12.2,
GNU Make 4.3; tracked tree clean before and after; 7,741 seconds.

**Result: exit 0.**

| Term | Status | Reasons |
|---|---|---|
| SCENARIO_PARITY | PASS | none |
| GAMEPLAY_RELIABILITY | PASS | none; 36 of 36 branches, baseline v3, no blocking item open |
| PLAYABLE | PASS | none |
| FULL_COMPLETION | PASS | none; both completion checks PASS |
| M4_ACCEPTED | PASS | none |

37 of 37 declared checks have status PASS and exit 0; none is NOT RUN:
26 scenarios, the per-prefix protocol (26 scenarios, 947 boots, no
divergence), 2 gameplay regressions (thief recovery, thief bag drop),
2 persistence checks, 2 launcher sub-checks, the playable session gate,
2 completion checks, and the sources prerequisite. The R5 record passed
every form and anchoring check: committed at `HEAD`, reviewed commit an
ancestor, only the record and the manifest pointer changed since it.

**Evidence.** Report SHA-256
`54617453c31d7ad757a9204986cb0e8ee383da4633d1444c1c85bb07341f152c`.
Report, logs and configuration: branch `evidence/m4-acceptance`, commit
`09ea3e0816b263a7545161c565eb9d281d1e9291`, archive
`m4-formal-acceptance-523f2e5.tar.gz`, SHA-256
`937932128881df71306e9b9bbcc1b1eb3f730528b299d4edf9bf028dab08a8be`
(`SHA256SUMS` on the branch covers it and each file inside).

**Scope.** As stated in the R5 record: the pinned December 1977
reconstruction, local single-user play, with the accepted limitations. The
acceptance is bound to `523f2e5`; later documentation-only revisions still
pass `make m4-accept`, later code revisions report M4_ACCEPTED NOT YET by
design ([POST-M4-PLAN](../../POST-M4-PLAN.md)).
