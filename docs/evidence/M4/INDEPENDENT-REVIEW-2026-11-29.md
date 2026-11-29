# Independent adversarial review of the integrated M4 candidate (2026-11-29)

Reviewed revision: `3ed51a7` (`origin/main` `86e19d3` plus Phase D), against
the pre-integration baseline `98ed6c4`. Source pins: MIT Zork
`d94501340842e006791fce0757dc0043b8ec8916`; December reconstruction and
Confusion `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`.

**Who reviewed.** The instruction asked for a Codex review. Codex could not
run: its runtime rejected the configured models for the authenticated
account (`model_not_found`, `gpt-6.2-sol` and `gpt-5.3-codex-spark`). Under
AGENTS.md's fallback rule the same brief went to a fresh general-purpose
agent with no part in the implementation or the integration. It worked
read-only from a `git archive` extract. **This is not a Codex review.** A
Codex review is still owed if the maintainer wants one; the brief can be
reused once Codex is reachable.

**Verdict of the reviewer.** No BLOCKING finding against runtime semantics,
source provenance or the 500-point evidence. Two HIGH findings on the
integrity of the M4_ACCEPTED gate, eight MEDIUM, five LOW, four notes.

The reviewer did not run `make m4-check`, `make m4-accept`, `make test`,
the per-prefix targets or the completion, thief and persistence gates (the
machine was running an acceptance job). It did not re-capture any native
reference, check the 23 baseline-v1 branch claims beyond target existence,
or read the L0 scripts line by line.

## Findings and dispositions

"Fixed" means changed on the Phase D branch after `3ed51a7`, with a test.
The integrating session wrote the fixes; a second independent agent
reviewed them (section below).

| ID | Severity | Finding | Disposition |
|---|---|---|---|
| H1 | HIGH | The R5 check read the working-tree file, accepted a staged or locally edited record, and accepted any ancestor as the reviewed commit, with unlimited change after it. | **Fixed.** The record is read from `HEAD`; the tracked tree must be clean; between the reviewed commit and the checked commit only the record, the manifest and Markdown documentation may differ. A test runs real git (`test_record_checks_against_real_git`). The draft filter is still by file name; a record's content decides (`Maintainer acceptance: ACCEPTED`). |
| H2 | HIGH | M4_ACCEPTED could be PASS with the R5 requirement removed from the manifest, renamed, or pointed at a term. A test also asserted the record was absent, so the acceptance commit would have had to edit a test. | **Fixed.** Exactly one `R5…` requirement with its policy is required by `m4_check.py` itself. The real-manifest test no longer asserts absence, so it holds unchanged at the acceptance commit. |
| M1 | MEDIUM | Inherited `MAKEFLAGS` (`make -i m4-accept`) made failing targets exit 0. `MAKE` could be overridden. | **Fixed.** Targets run without `MAKEFLAGS`, `MFLAGS`, `GNUMAKEFLAGS`, `MAKEOVERRIDES`, `MAKELEVEL`; the report records what was removed and the make command; an overridden `MAKE` blocks M4_ACCEPTED. |
| M2 | MEDIUM | Baseline approval bound only the branch ids, so every branch could be re-pointed at one weak check. The approval is self-attested in an agent-co-authored commit. | **Partly fixed, remainder accepted with a limit.** The digest now covers each branch's covering checks. Descriptions, notes, recipes and test files are not bound. The record cannot prove who approved: it is a committed statement of decision D3, as ADR-0063 says. A maintainer-authored or signed commit would be stronger; that is the maintainer's choice. |
| M3 | MEDIUM | C2 `--save-dir` resolved a relative symbolic link against the current directory. The upstream exclusion could be bypassed and the slot written elsewhere. | **Fixed.** `normalize-path`, as C3 already used; two regression checks in `tests/persistence_cli_test.rkt`. |
| M4 | MEDIUM | A save lineage holds at most 256 restore-then-save generations (and 1,000,000 recorded draws); the next save ends the session. | **Documented, not changed.** SEMANTICS states the bounds. Not reached end to end by the reviewer or here. Tracked with M5. |
| M5 | MEDIUM | A host store failure during the game's `save` ends the session. On `restore`, failures other than the recognised image errors propagate. | **Documented; one part deliberately kept.** Strict failure of an internal error during restore is the authoring session's reviewed design, pinned by `tests/game_command_activation_test.rkt` ("internal failures must remain strict"), and follows the project's strict-failure rule. D2's "a failed restore leaves the session intact" is implemented for an absent, unreadable, invalid or divergent image. Whether a failed save should be softened is **open for a maintainer decision**. |
| M6 | MEDIUM | `thief.stolen-objects-released` evidence was wrong: the painting was already in the Treasure Room at checkpoint 212, with the thief alive; his bag was empty when he died, so the bag drop is not exercised. | **Evidence corrected.** Confirmed from the native checkpoints. The branch description, its note, the backlog entries, FULL-COMPLETION and the dispositions now say what the route shows. The required branch id is unchanged, **but what it covers is narrower than the text the maintainer approved under D3.** **Closed afterwards:** the maintainer directed that the thief scenario be completed. `test-m4-thief-bag-drop` exercises the bag drop natively and in Racket, and the maintainer approved baseline v3, in which the branch requires both checks. |
| M7 | MEDIUM | An image saved in one host time zone is silently refused in another; the player sees `Restored.` either way. | **Mitigated.** A refused existing image now produces a launcher diagnostic on the host's error port; an absent image stays silent as natively. The zone dependence itself is unchanged and documented. |
| M8 | MEDIUM (reviewer: could be LOW) | Caller identification is by defining ATOM and unchanged GVAL, not closure; SEMANTICS and a loader comment said "closure" and "lexical". | **Wording corrected.** Not reachable today (hash-verified sources, no evaluator). Passing closure identity from the compiler is deferred. |
| L1 | LOW | Images carry no runtime provenance (`runtime.commit` is "unknown") and `runtime`/`boot_clock` fields are unverified. | Accepted for M4; release item A4/A6. |
| L2 | LOW | The checksum is integrity, not authenticity; a same-UID forger can produce another self-consistent history. | Accepted: the documented local trust boundary. |
| L3 | LOW | Store edge cases: no `O_NOFOLLOW`, a FIFO at the slot blocks, ownership unchecked, case-sensitive exclusion. | Accepted for local single-user use; release item A6. |
| L4 | LOW | Seven conformance tests need full git history. | Accepted; CI uses `fetch-depth: 0`. To be stated in the L0 documentation (#178). |
| L5 | LOW | The manual pin is in `scripts/conformance_evidence.py`, not `sources.lock.json`. | Accepted; candidate change under #178. |
| N1 | NOTE | `inventory_manual.py --check` byte-unstable across Racket versions. | Fixed earlier on this branch (key order sorted). |
| N2 | NOTE | The hosted reference job now also runs the completion routes. | Observed: the hosted job on `3ed51a7` finished within its limits (run 46269913035). |
| N3 | NOTE | Some plain-`racket` tests outside m4-check have no raising handler. | Pre-existing; not changed here. To be filed. |
| N4 | NOTE | The score ledger is produced by the runtime under test; SCORE-MAX 500 is also a native checkpoint value. | No action. |

## What the reviewer found sound

- With no observer, SAVE and RESTORE behave as before `98ed6c4`; `mdl/` has
  no game-specific logic and no `zork/` import.
- C2 and C3 cannot be confused: different profiles, clock modes and RNG
  sources; a C3 image is refused by C2 validation.
- Replay divergence detection compares inputs, clock observations, state,
  transcript digest, RNG and seed at the SAVE boundary.
- All 13 pinned source hashes match; FLOAD bytes are verified at read time.
- The C3 save directory handling and the atomic write.
- The cited turn numbers for the clocks and the save points, except M6.
- The 500-point ledger (115 + 193 + 10 + 182), 23 scored objects, the
  December pin, and the absence of any seed override, RNG install or state
  injection in the tests and probes.
- Every plain-`racket` test that an M4 target runs installs a raising check
  handler; timeouts fail; skipped runs block acceptance.

## Review of the fixes

A second fresh agent reviewed `git diff 3ed51a7 7ffeb97` read-only. No
BLOCKING or HIGH finding. It confirmed the fixes for H1, H2, M3 and M7, the
recomputed baseline digest (36 branches, version 2), the corrected thief
notes against the native checkpoints, all 23 source line references in the
post-M4 plan, and that GNU make 4.3 does not export `MAKE`, so a plain
`make m4-accept` is not blocked. It did not run the aggregate gates.

| ID | Severity | Finding | Disposition |
|---|---|---|---|
| F1 | MEDIUM | The revision binding exempted whatever path the manifest named as the record (a test file with the record in a comment passed), and any manifest edit. | **Fixed.** The record must be a Markdown file under `docs/` and not a symbolic link; the manifest may differ from the reviewed commit only in R5's `maintainer_record`. |
| F2 | MEDIUM | `MAKEFILES` was not scrubbed, so a makefile with `.IGNORE:` still turned failures into exit 0. | **Fixed.** Added to the scrubbed variables. |
| F3 | LOW | Rename detection hid a file moved to `docs/*.md`. | **Fixed.** `git diff --no-renames`. |
| F4 | LOW | assume-unchanged and skip-worktree files escaped the clean-tree check. | **Fixed.** `git ls-files -v` flags are refused. |
| F5 | LOW | `--save-dir` gave a raw `normalize-path` error when the pinned sources were absent. | **Fixed.** The missing-sources message comes first. |
| F6 | LOW | Stale wording about the digest; the restore diagnostic described too broadly; the R5 draft did not mention M6. | **Fixed** in M4-CHECK, the docstring and SEMANTICS; M6 is in the R5 draft's remaining limitations. |

Residual trust the reviewer listed and this change does not remove:
untracked or ignored files such as `compiled/*.zo` are outside the
clean-tree check; `PATH` decides which `make`, `racket` and `raco` run; the
tree and `HEAD` are checked after the targets ran. The gate is a guard
against drift and mistakes on a maintainer's own machine, not against a
local adversary. Tests for F1, F3 and F4 run real git
(`test_manifest_may_change_only_in_the_record_pointer`).

Practical consequence for the acceptance commit: copy the draft to make the
record (do not `git mv` it: `test_real_draft_never_counts` needs the draft
to remain); any evidence added with the record must be Markdown under
`docs/`.
