# PR #180 infrastructure rebase on M4 mainline

Date: 2026-11-27. This record supplements the original, revision-bound
[`BASELINE.md`](BASELINE.md) and [`REMEDIATION.md`](REMEDIATION.md); it does
not change their observed results. PR #180's original head is
`89588d3ebf86af3f6bcbed3f4f23dffa2efe6608`, preserved locally as
`preserved/pr180-head`. The rebase starts from mainline
`98ed6c44899836602dea2e31a9de3d52bebf6c39` (PR #210). The amended
rebase commit is recorded by `git rev-parse HEAD` in the candidate checkout.

The locked sources are unchanged: MIT Zork
`d94501340842e006791fce0757dc0043b8ec8916`, reconstructed Zork and
Confusion `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`, manual
transcription `89707367b951ea79bedc71f51ab213886e0f62ce`.
The PR changes no production runtime or game source. Confusion remains a
separate GPLv3 reference dependency; no reference implementation was copied.

## Rebase and changed fixture classification

The six commits rebased with one `docs/STATUS.md` conflict. The resolution
keeps current M4 status and adds the parallel conformance status link.
The first `make test-conformance-harness` under Python 3.12 and Racket 7.9 BC
exited **2**, 30 passed and two failed: mainline #199 now requires MDL ATOM
arguments at `mdl-gval` and `mdl-apply`, but the PR's `#lang mdl` observer
passed Racket strings. The observer now looks up the generated global atom
read-only and passes seeded root atoms for TYPE, PRIMTYPE and ASCII. This
changes the test boundary only. The harness then exited **0**, 32 passed.

The first `make test-manual` on the rebased runtime exited **2** with 72
PASS, 14 XFAIL and **2 XPASS**: `PRINT` passed on both the loader and
`#lang mdl` paths after #173 B1/B2 merged into main. The observed result
was FIX 17 with explicit output `\n17 `, exactly the fixture's existing
expected result. The retained pinned Confusion capture for this same input
has `result_output` `\n17 17\n` (explicit PRINT plus LISTEN's result),
consistent with the fixture observation. No output expectation was changed.
`PRINT` is not one of the 20 formally pinned entries in
[`native-agreement.json`](native-agreement.json); this row is a scoped
review of the retained native observation, not a claim of corpus-wide
native agreement.

The original manifest is copied, byte for byte, to
[`manifest-522b563.json`](manifest-522b563.json) so its 72 PASS / 16 XFAIL
[`manual-summary.json`](manual-summary.json), native capture and agreements
continue to validate against the original fixture digests. The live manifest
removes only the two resolved `PRINT` gap annotations. A contract test
requires every other fixture field to be identical to the archived manifest.
The final manual rerun exited **0** with **74 PASS, 14 XFAIL, 0 FAIL and
0 XPASS** across 44 fixtures and two execution paths. The 14 XFAILs remain
issue-linked; L0 itself is incomplete and #178 stays open.

## Verification status

| Command | Exit | Result |
|---|---:|---|
| `git diff --check 98ed6c4...HEAD` before follow-up edits | 0 | No whitespace errors |
| `PYTHONPATH=.sandbox-pydeps/lib make PYTHON=/usr/bin/python3 test-conformance-harness` | 2 | Python 3.9.2 cannot parse `match` in the PR's runner; Python 3.12+ is required |
| `PYTHONPATH=.sandbox-pydeps/lib make PYTHON=/usr/local/bin/python3.12 test-conformance-harness` before the observer fix | 2 | 30 passed, two failed on ATOM-only runtime calls |
| Same harness command after the observer fix, before the archive test | 0 | 32 passed |
| `PYTHONPATH=.sandbox-pydeps/lib make PYTHON=/usr/local/bin/python3.12 test-manual` before reclassification | 2 | 72 PASS, 14 XFAIL, 2 XPASS (`PRINT` on both paths) |
| Same manual command after reclassification | 0 | 74 PASS, 14 XFAIL, 0 FAIL, 0 XPASS |
| `PYTHONPATH=.sandbox-pydeps/lib make PYTHON=/usr/local/bin/python3.12 test` | 2 | Racket tests passed, Python collection lacked `ptyprocess` in this temporary dependency path |
| `PYTHONPATH=.sandbox-pydeps/lib:/usr/lib/python3/dist-packages make PYTHON=/usr/local/bin/python3.12 test` | 0 | 5,656 Racket tests; 136 Python passed, one deselected |
| `make -o sources PYTHON=/usr/local/bin/python3.12 test-historical` | 0 | Historical reader, loader, placement, channel, HELP/INFO and HANDLE tests passed; the pinned source checkout was verified read-only beforehand |
| `M3_NATIVE=require MAKE=/tmp/pr180-make make PYTHON=/usr/local/bin/python3.12 m3-check` | 0 | Seven stages PASS, including fresh native capture and strict parity |
| Final `test-conformance-harness` after the archived-manifest regression | 0 | 33 passed |
| `MAKE=/tmp/pr180-make make PYTHON=/usr/local/bin/python3.12 m4-check` | 0 | 26 scenarios, replay persistence and two playable subchecks passed; SCENARIO_PARITY PASS, GAMEPLAY_RELIABILITY NOT YET (20/23), PLAYABLE NOT RUN, FULL_COMPLETION NOT RUN, M4_ACCEPTED NOT YET. The report says `79b2aac (dirty)` because the rebase fixes were not yet committed. |
| `/tmp/pr180-make PYTHON=/usr/local/bin/python3.12 m3-source-progress` | 0 | 1,229 forms loaded, zero skipped. Its nested make calls invoked the repository source verifier; both pinned trees remained clean afterward. |

The Racket commands used `TMPDIR=/tmp` and
`PLTCOLLECTS=:/home/thomas/project/racket/mdl-racket-zork-harness/.claude/worktrees/pr180-consolidate`.
`/tmp/pr180-make` is a local wrapper: for `sources` it checks the two
locked commits, expected remote URLs and clean working trees without
running `git checkout`; for other targets it invokes `/usr/bin/make -o
sources`. This avoids checkout writes for the aggregate gates. The
`m3-source-progress` script's nested make calls did invoke `make sources`;
they checked out the same pinned commits and left both tracked trees clean.
The source check exited 0, and the pinned `mdli` SHA-256 was
`6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`.
The M4 result is a regression result only: three required save branches and
both PLAYABLE and FULL_COMPLETION gates remain uncovered. The final
`make m4-accept` with per-prefix checks is a later acceptance gate.

The separate original CI runs on PR #180 were successful on its old head;
they do not validate the rebased head. No remote
CI has run for the local candidate. Inventory regeneration needs the pinned
manual Git checkout; a local `git clone` of that checkout exited 128
(`Could not resolve host: github.com`), so this one check is **NOT RUN**
locally. The CI workflow fetches that manual revision before checking it.

## Preserved history and independent review

The original L0 evidence names `65ec0f4069caa2c0e1590ca7c4d396f9c2209fb2`
as both runtime and runner revision. A plain rebase would leave that commit
unreachable in a fresh CI checkout, so the rebased branch has a deliberate
zero-tree merge, `586add26b50d27d6e004d207b34e3958a9c255d9`, whose
second parent is the original PR head `89588d3...`. This retains the exact
historical evidence blobs and permits a fast-forward update of PR #180.
`git diff --exit-code 586add2^1 586add2`,
`git merge-base --is-ancestor 89588d3 586add2`, and the same ancestor
check for `65ec0f4` all exited 0. The mainline diff remains infrastructure
and documentation only.

A fresh `git clone --no-local` into `/tmp/pr180-fresh` had no alternates and
contained `65ec0f4` as a commit. Its `test-conformance-harness` exited 0
with 33 passed, exercising validation of the original retained evidence
without relying on objects from the developer's shared clone. In that same
clean checkout, `make test-manual` exited 0 with 74 PASS and 14 XFAIL,
0 FAIL and 0 XPASS. Its revision-bound report is retained as
[`rebase-manual-summary.json`](rebase-manual-summary.json) with runtime and
runner revision `586add26b50d27d6e004d207b34e3958a9c255d9` and
passes `validate_manual(..., historical=True)` against the active manifest.
The later evidence-only commits change neither runtime nor runner digest.

Independent Codex review found the unreachable-evidence risk above and
stale mainline labels in README/STATUS; both were corrected. It also noted
that the PRINT native row is a scoped consistency check, not a formal
native-agreement entry; that limit is stated above. No production-runtime,
mutation, control-flow, session-ownership or security boundary change was
found in this PR. The reviewer agreed the zero-tree merge strategy was
sound, but its final recheck of the completed graph could not run because
the independent agent hit a usage limit. It remains a required review
before merging.

Security impact: no new MDL evaluator or file access. The runner executes
only checked-in fixtures in temporary directories with process limits; these
limits are not a sandbox for untrusted input. No game, golden reference or
upstream file changed. Next: finish local gates and review; publish the
rebased infrastructure only after CI and review can run.
