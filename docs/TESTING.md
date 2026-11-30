# Test strategy, reference capture, and parity contract

## Release #214 A7: release qualification and acceptance (2026-11-30)

ADR-0066, implemented in `scripts/release_check.py`; proposed, not yet
accepted by the maintainer. Neither target is part of `make test`, `make
m4-check` or CI.

```bash
make release-check PLATFORM=linux-x86_64-racket-7.9-bc-local   # one platform, this commit
make release-check PLATFORM=<id> RELEASE_CHECK_ARGS=--dry-run  # the plan only (exit 3)
make release-accept                                            # validate the committed evidence
python scripts/release_check.py template --version v0.1.0-rc.1 [--check]
```

`RELEASE_VERSION` (default `v0.1.0-rc.1`) names the directory
`docs/evidence/releases/<version>/`. `release-check` runs on a clean,
committed checkout with full history (the M4 baseline commit present), no
untracked files outside `.gitignore` (add local tool directories to
`.git/info/exclude`; this version's `qualification/*.json` are allowed), no
`RACKET` variable naming another racket than the one on `PATH`, on the
toolchain the platform declares (on GitHub Actions also `GITHUB_RUN_ID`,
`GITHUB_REPOSITORY` and `GITHUB_SHA` equal to `HEAD`), and takes hours: it
runs every check
of the platform, including `make m4-check` and `make m4-accept` (which
includes the per-prefix protocol). It writes
`qualification/<platform-id>.json` beside the manifest and logs to
`artifacts/release-check/<version>/<platform-id>/`. Run every platform on
the same reviewed commit, then commit the reports (with
`TECHNICAL-REPORT.md`) on a descendant; the maintainer commits
`MAINTAINER-RECORD.md`, written from `MAINTAINER-RECORD-TEMPLATE.md`; then
`make release-accept`. Script exit codes: `check` 0 PASS, 1 FAIL or refused
precondition, 2 usage, 3 NOT RUN (a pending placeholder) or dry run;
`accept` 0 accepted, 1 refused, 2 usage, 3 not yet (a required report, the
record or required evidence not committed). Through make a non-zero exit
shows as `Error N` and make exits 2. With the proposed rc.1 manifest every
platform still has two pending placeholders (packaging and licensing), so
`check` cannot exit 0 yet.

The three release checks that are real (#214):

- `make test-release-usability`: `launcher_test`,
  `launcher_usability_test`, `lang_module_printing_test`,
  `readme_examples_test` and `persistence_cli_test` (about 4 min). The
  manual DrRacket check stays a maintainer item.
- `make release-smoke-install` and `make release-smoke-persistence`
  (`scripts/release_smoke.sh`, under a minute each). Each clones the
  committed HEAD into a new directory under `$TMPDIR` and installs it with
  `raco pkg install --auto --link --name mdl-racket` into an empty
  `PLTADDONDIR`, with `PLTCOLLECTS` unset. It then runs `racket -l
  zork/sources -- fetch`. Network is needed to github.com and, where the
  Racket installation lacks a declared dependency (`rackunit-lib` on the
  minimal Docker images), to the Racket package catalog. The script checks
  that the `zork` collection resolves inside the clone and that the game was
  fetched into it. With `RELEASE_SMOKE_SOURCES=<mdlzork checkout>` it copies
  that checkout and only verifies it; that is not the player path, so the
  run ends with exit 3 and never counts as a release check PASS.
  - `install` checks the verifier, `--help`, `(require zork)` and a session
    that quits at once.
  - `persistence` saves on the command line with `--game-save-dir` on the
    fixed clock, then restores in a fresh command-line process and in a
    fresh `run-zork` process.

  Transcripts are compared byte for byte with `tests/release-smoke/*.txt`,
  which are regression goldens recorded from this runtime and reviewed by
  hand. SAVE/RESTORE parity with Confusion is the M4 C3 evidence. Logs are
  in `artifacts/release-smoke/<mode>/`. Exit 0 PASS, 1 FAIL with the step and
  a diff, 2 usage.

Tests: `tests/test_release_check.py` in `make test-python`, offline. Each
case builds a temporary git repository (an M4 baseline tagged
`m4-accepted`, a reviewed commit with the release directory, an acceptance
commit) with an isolated git configuration. `accept`: the positive path;
not yet for a missing record, an uncommitted record, a missing required
report or evidence file; refused for reports naming different commits, a
record naming another commit, a reviewed commit that is not an ancestor, a
FAIL report, a report with a NOT RUN check, a result that does not follow
from its checks, a report passing a pending check, tampered tree, version,
toolchain, artifacts or manifest hash, an unknown file in `qualification/`,
any changed path outside the allowlist (code, README, LIMITATIONS, other
files in the version directory), a manifest changed after review, a dirty
tree, skip-worktree and assume-unchanged flags, the template as record
(with and without its marker line, partly filled), three forms of draft,
another version's record copied, a symbolically linked record or report,
each missing field, bad field values, duplicate fields, a field inside an
HTML comment, uncited platform results, an unknown manifest key, a wrong
schema version, a stale template, a non-empty `SHA256SUMS` without
artifacts, declared artifacts, a moved `m4-accepted` tag, an edited M4
record and drifted game-file hashes. Schema: 23 refusals. M4 rules on
m4_check-shaped reports: the revision-binding reason alone passes; any
other reason, alone or added, fails; the reason must name the record, its
reviewed commit and a changed path; mode, exit code, commit, dirty flag,
terms, checks and the per-prefix entry are each required. A drift guard
builds the reason with `m4_check.m4_accepted_term` itself. After the PR #231 review, more cases: the declared M4
per-target timeout (schema, passed as `--target-timeout`, judged against
`mode.target_timeout_s`); `make -f Makefile` with `RACKET=` pinned and a
foreign `RACKET` refused; records with an unclosed comment, a stray `-->`,
` ``` ` or `~~~` fences refused; a report whose command is not the planned
one, a PASS M4 check without its report reference, CI reports missing the
run id, repository or matching `GITHUB_SHA`, and records not citing the CI
run; untracked files and an ignored `GNUmakefile`/`makefile` refused,
ignored files allowed; six false citations (`did not PASS`, a second
result word, a longer or embedded platform id, a non-list line, a repeated
result) refused and a parenthesised note accepted; duplicate JSON keys and
NaN/Infinity; odd manifest types never raise; CRLF records read; draft
headings only in the first H1; a crash after the m4-accept report (no
`Error 3`); a timed-out check's grandchild killed with its group; a
symbolically linked report file or directory; draft evidence refused once
a report exists and NOT YET before. `check` (real
`make`, a fake Makefile whose m4 targets write reports): all PASS then
accept; a pending placeholder (exit 3, then refused by accept); stop at
the first FAIL and `--keep-going`; four M4 rule failures; a stale M4
report never judged; `M4_CHECK_ARGS` from the environment ignored; refusals
without a report for a dirty tree, a hidden index flag, five toolchain
mismatches, an inconsistent or uncommitted manifest and an overridden
`MAKE`; a check that edits a tracked file; a timeout; dry run; usage
errors. The committed rc.1 files: schema, pins and the 13 hashes against
`sources.lock.json` and `zork/pinned-game-manifest.rkt`, the M4 baseline
fields, the pending placeholders, and the template (generated, and refused
as a record).

## Release #214 A1.2/A1.6: player source acquisition in Racket (2026-11-30)

`racket -l zork/sources -- fetch [--update]` (ADR-0069) clones only the
mdlzork pin with git, applies the immutability checks of
`scripts/fetch_sources.py`, and runs the A1.1 verification. Tests:
`tests/game_sources_fetch_test.rkt`, in the smoke suite. They use no
network: each case builds a local fixture repository with `git init` under
`(find-system-path 'temp-dir)`, with an isolated git environment (temporary
`HOME`, `GIT_CONFIG_NOSYSTEM=1`), and passes it to `fetch-game-sources`
through `#:url`, `#:commit`, `#:dest`, `#:game-subdir`, `#:files` and
`#:extra-files`. Covered: clone then verify; a repeat run is a no-op (the
origin is removed first, so any remote contact would fail; HEAD, reflog and
file times are unchanged); a missing commit without `--update` (refused,
hint) and with it (fetched); a modified or untracked-file checkout (refused,
unchanged); a wrong remote; a destination that is not a git repository;
clone and fetch failures (git's message included); a hash mismatch after
checkout; the caller's `GIT_DIR`/`GIT_WORK_TREE` ignored; a malformed
commit refused before git runs; git missing from `PATH` (exit 2, in-process
and through the CLI); fetch usage errors (exit 2). After the #227 review:
`core.autocrlf=true` in the user's configuration (fresh clone and existing
checkout keep LF bytes); an empty `.git` inside an enclosing repository
(refused, the enclosing HEAD and objects unchanged); a destination written
as `L/../mdlzork` through a symbolic link (one physical path); a `.git`
file, a dangling and a live symbolic link as the destination (refused); a
modified checkout with `--update` (nothing fetched); a clean checkout on a
branch at the pin (detached); an interrupted `--no-checkout` clone (hint);
a user's `url.insteadOf` (no mismatch); configuration in
`GIT_CONFIG_PARAMETERS` kept; an `ssh://` URL refused by
`GIT_ALLOW_PROTOCOL`. The fixtures clear the caller's git repository and
configuration variables. The git-dependent cases print `SKIP (git not
found on PATH)` and a count when git is absent; the no-git cases always run.
`MDL_FETCH_TRANSCRIPTS=1` prints each diagnostic as the command writes it.
Under `MDL_PINNED_SOURCES=1` (`make test-historical`, after `make sources`)
one more case runs `fetch` on the real checkout and requires the no-op path;
it first checks that the checkout is clean and detached at the pin, and does
not run `fetch` otherwise, so it never checks anything out in `.cache`.

## Release #214 A1.1: `make sources` verifies the pinned game files (2026-11-30)

After `scripts/fetch_sources.py` checks out both pinned commits, `make
sources` runs `racket zork/sources.rkt`, which checks the 13 FLOAD-chain
files (`zork/pinned-game-manifest.rkt`) and `MDL/MADADV.HELP` and
`MDL/MADADV.INFO` (`zork/read-only-file-specs.rkt`) by SHA-256, refuses a
symbolically linked game directory, `MDL` directory or pinned file, and checks
that the manifest's commit is the mdlzork pin in `sources.lock.json`. It is
read-only, depends on the base collection only (`racket/base`, `json` and,
since A1.2, `racket/system` and `racket/path`; it runs before CI installs
any test library), and exits 0, 1 (problems on stderr) or 2 (usage).
`make sources` therefore needs Racket as well as Python and git (players use
the Racket-only `fetch` command above). Tests:
`tests/game_sources_verify_test.rkt` (synthetic directories and the CLI in
the smoke suite; the fetched directory under `MDL_PINNED_SOURCES=1` in
`make test-historical`).

## M4 #199: binding primitives reject non-ATOM names (2026-11-26)

`tests/binding_atom_string_test.rkt` (in `make test`) covers SETG, GVAL,
GASSIGNED?, SET, LVAL, VALUE, GUNASSIGN and MANIFEST with a STRING, a FIX and
a quoted FORM, at top level and inside a FUNCTION; after each rejected STRING
call it checks that the spelled ATOM was not interned (`LOOKUP` on the
search path) and that a preset ATOM kept its value (no SETG/SET/GUNASSIGN
effect, no MANIFEST mark). ASSIGNED? keeps its existing check. It also covers
the host boundary: `mdl-session-global`/`mdl-session-call` with string names
(OBLIST trailers included) never intern, an unread name fails as an
unassigned global, `mdl-session-find-atom` returns #f for it, and a Racket
string passed as an MDL argument is an MDL STRING. `tests/declaration_test.rkt`
holds the original MSETG/PSETG cases (the former XFAIL). Evidence and
failing-before counts: `docs/evidence/M4/I199-STRING-ATOM.md`.

## M4 attached-declaration violation sweep (diagnostic only; `make m4-decl-sweep`, 2026-11-26)

Issue #196 ("sweep first"). `make m4-decl-sweep` runs
`tests/decl_violation_sweep.rkt`: **not** part of `make test`, `make
m4-check` or any scenario target, and not a parity check. It turns on the
host-only, test-only decl-violation recorder (SEMANTICS "Diagnostic-only:
attached-declaration violation recorder") through the scenario runner's
`current-m4-decl-violation-recorder` parameter, so an attached `#DECL`
check that would fail is recorded and the run proceeds. Since the #196
amendment (2026-11-26) production enforces no attached `#DECL`, so each unit
also runs a second time without the recorder (the production result,
`result_without_recorder` in the report; logs `NAME.production.log`).

Units, each run in its own racket process, one at a time:

* every gated scenario of `tests/scenarios/m4-manifest.json`: its own test
  module (single-run mode, every READSTRING entry's output and checkpoint,
  the whole transcript and end state, declared prefix re-runs);
  balloon-ledge is one of them since #196 (before, it was a separate
  "frontier" unit run against its reference);
* the probe routes of `tests/decl_sweep_probes.json`: one boot, the whole
  transcript (D1 only) compared with the native transcript-only capture
  `docs/evidence/M4/decl-sweep-probes-reference.json`
  (`python3 -I scripts/probe_decl_sweep_reference.py OUT.json`: T1 and T1b,
  pipe mode, fixed clock and seed, fresh game copy under `$TMPDIR`);
* `sphere-clock-direct`: a host call of SPHERE-FUNCTION after a boot, with
  PRSVEC as CLOCK-DEMON leaves it (ours only, no route).

Each violation carries k, the READSTRING entries made when it happened (it
belongs to command k, 1-based; 0 is the boot). Sites are deduplicated by the
`#DECL`'s file, line, column and binding, resolved by parsing the loaded
files with the project reader. Output: `docs/evidence/M4/decl-violation-sweep.json`
(sanitized paths), per-unit results and logs in `artifacts/decl-sweep/`
(divergence reports of units that diverge under the recorder go to
`artifacts/decl-sweep/scenario-divergence/`, never to the scenario targets'
directory). Exit 0 when every unit produced a result (a unit that diverges
from native with the recorder on is data) and the report was written.
Options: `M4_DECL_SWEEP_ARGS="--units a,b --reuse --out P --work D"`.

## Reference corpus size policy (ADR-0065, 2026-11-26)

`scripts/reference_size_audit.py` reports the tracked files under
`docs/evidence/`, `tests/scenarios/` and `tests/fixtures/` against
[`docs/evidence/reference-corpus-policy.json`](evidence/reference-corpus-policy.json):
a soft total budget of 64 MiB and a single-file limit of 8 MiB, each
exceedable only with a recorded justification. `tests/test_reference_corpus.py`
(in `make test-python`) enforces both. Audit of 2026-11-26 on `main` `5b27177`: 41.59 MiB in 558
files; the largest file is 5.91 MiB. Reference updates are explicit changes
made by the capture tools and reviewed; a normal test run never replaces an
accepted reference (related, to be changed: the diagnostic target
`make m4-decl-sweep`, outside `make test` and `make m4-check`, rewrites its
committed report).

## M4 acceptance-term check (`make m4-check`, 2026-11-25)

`make m4-check` (`scripts/m4_check.py`, epic #163 Phase 7) runs every check
declared in [`tests/scenarios/m4-manifest.json`](../tests/scenarios/m4-manifest.json),
one at a time: `make sources`; the twenty-six M4 native-parity scenario targets;
the WP4 persistence check `test-m4-replay-persistence` (a separate entry,
never counted as a scenario); and the PLAYABLE evidence sub-checks
`test-m3-session` and `test-m3-launcher`. It then reports the five
acceptance terms of [STATUS](STATUS.md) separately, never as one PASS:

| Term | Rule in `m4_check.py` |
|---|---|
| SCENARIO_PARITY | PASS only if every declared scenario target exits 0 (scope: N scenarios, each under one fixed clock and seed); FAIL if any fails, if `--per-prefix` fails, or if the manifest is incomplete; NOT RUN if any scenario did not run |
| GAMEPLAY_RELIABILITY | per required branch of [`gameplay-branches.json`](evidence/M4/gameplay-branches.json): UNCOVERED (no covering check), PASS (all covering checks ran and passed), FAIL, or NOT RUN. The term is FAIL if a covering check failed; NOT YET while any required branch is UNCOVERED or a blocking inventory item is open, or while the branch list is not maintainer-APPROVED (`list_status`; baseline v1 approved 2026-11-26); NOT RUN if a covering check did not run; PASS only otherwise. Discovery runs (failure-inventory cases) never count as coverage |
| PLAYABLE | NOT RUN: no verified PLAYABLE gate exists. The sub-checks are run as evidence; a failing one makes the term FAIL; passing ones never make it PASS |
| FULL_COMPLETION | NOT RUN: no complete-game check is declared (Phase 6) |
| M4_ACCEPTED | PASS only if all four terms PASS and every `m4_plan_requirements` entry is met (R5 needs a committed maintainer record with the required lines and sections, `maintainer_record_policy`); otherwise NOT YET with the unmet list |

**Statuses.** PASS; FAIL; NOT RUN (not executed: skipped, prerequisite
failed, or no check exists); NOT YET (what exists was executed, the
requirements are not met).

**Exit policy.** 0 when no term and no executed check is FAIL (NOT RUN and
NOT YET are allowed); 1 on any FAIL, including an incomplete manifest or a
failed `make sources`; with `--require-accepted`, 3 when M4_ACCEPTED is not
PASS and nothing failed (approved, ADR-0063 amendment 2026-11-26). Ordinary
PR CI runs `make m4-check` (regression result). The final milestone gate is
`make m4-accept` (`--require-accepted --per-prefix`, report
`artifacts/m4-accept/m4-check.json`); it exits 3 until M4_ACCEPTED is PASS.
The console's last lines and the JSON fields `regression_result` and
`milestone_acceptance` state the two results separately; exit 0 from
`make m4-check` is never milestone acceptance.

**Options** (`make m4-check M4_CHECK_ARGS="..."`): `--scenarios-only` (only
`sources` and the scenario targets; persistence and PLAYABLE sub-checks NOT
RUN); `--per-prefix` (adds `make m4-scenarios-per-prefix`, slow);
`--skip TARGET` (repeatable; reported NOT RUN, so a skipped scenario makes
SCENARIO_PARITY NOT RUN); `--require-accepted`. `M4_TARGET_TIMEOUT` bounds
each target (default 1800 s; a timeout is a FAIL).

**Output.** `artifacts/m4-check/m4-check.json` (git commit, branch and dirty
flag, `sources.lock.json` commits, Racket and Python versions, mdli sha256
for provenance, manifest sha256s, every command with exit code, duration and
log, the terms with scope and reasons, the exit code) and one log per target
in `artifacts/m4-check/logs/`; a failing target's last 40 log lines are
printed. A result is the technical result of that commit; a local branch run
is never mainline acceptance.

**Manifest completeness.** `tests/test_m4_check.py` (in `make test-python`)
fails when a `test-m4-*` Makefile target is not in the manifest, a
`tests/scenarios/*.json` file is neither a scenario nor excluded with a
reason, the manifest's `runner_test` list differs from the Makefile's
`M4_SCENARIO_TESTS` (`m4-scenarios-per-prefix`), a target does not run its
runner test, or a gameplay branch cites a check m4-check does not run. The
same check runs at the start of `make m4-check`. The term rules are tested on
fake results there (any scenario failure fails SCENARIO_PARITY; an uncovered
branch or an open blocker keeps GAMEPLAY_RELIABILITY from PASS; M4_ACCEPTED
is never PASS unless all four terms PASS).

**CI.** The reference workflow runs one `make m4-check` step (skipping the
two M3 sub-checks that earlier steps already ran) in place of the twelve
per-scenario steps; per-target logs are uploaded with
`artifacts/m4-check/`. Evidence: [M4-CHECK.md](evidence/M4/M4-CHECK.md).

## M4 scenario runner (2026-11-24)

The twenty-six M4 native-parity scenarios (`make test-m4-house-cellar`,
`-mailbox-drop`, `-orphan-prompt`, `-top-parser`, `-sword-glow`,
`-troll-combat`, `-parser-ambiguity`, `-cyclops-room`, `-mirror-bat`,
`-strange-passage`, `-help-info`, `-grue-resurrection`, `-grue-refusal`,
`-troll-death`, `-treasure-deposit`, `-thief-robbery`, `-cure-recovery`,
`-lamp-burnout`, `-match-clock`, `-boat-river`, `-dam-sluice`, `-maint-leak`,
`-coal-machine`, `-gas-room`, `-balloon-ledge`, `-thief-fight`) run through one shared driver,
`tests/m4_scenario_runner.rkt`. Each test file keeps only its command list,
its scenario-specific reference assertions, its read-only checkpoint function
and its post-FLOAD sections. Every comparison is byte-exact after ADR-0053
D1 only (the Confusion/LISTEN banner and the `"DONE"` line); nothing else is
normalised. Evidence: [SINGLE-RUN-RUNNER.md](evidence/M4/SINGLE-RUN-RUNNER.md).

**Single-run mode (default).** One boot (`<FLOAD "77loadall.mud">`, then
SAVE-IT through the host loop on the fixed clock 250776000/UTC) is fed all n
commands. The host-only READSTRING observer (ADR-0061, `#:input-observer`;
no runtime hook was added) snapshots, at the entry of READSTRING call k
(k = 0..n, k commands consumed):

- the output so far, which must equal the native prefix-k stdout up to and
  including its (k+1)-th RDCOM prompt `>` (the reference probe's own
  `prompt_head` split; the runner requires exactly k+2 prompts in that stdout
  and n+2 in T1, so an ambiguous split is a strict error, never a guess);
- the scenario's read-only checkpoint, which must equal the reference
  diagnostic checkpoint k (run X1, taken at READSTRING entry k). Reading the
  checkpoint must not change the RNG state or the storage ledger;
- the characters READSTRING call k consumed: exactly command k+1 and its
  newline (k < n), or end of input (k = n).

At the end of the run (D3 input exhaustion) the whole output must equal the
native T1 stdout, which includes T1's own end-of-input tail, and the final
state must equal end checkpoint n.

*Prompt split (ADR-0062 amendment, M4 S10).* By default every `>` of a
native stdout counts as a prompt. A scenario whose game text itself contains
`>` declares `#:prompt-split 'line-initial` (today only help-info: the help
file's `'attack <villain> with <weapon>'`), and then only a `>` at the start
of a line counts. The count check is the same strict one; the reference
records the split its capture used (`prompt_split`) and the runner requires
the scenario to declare the same. Only terminal READSTRINGs are entries: a
READSTRING from a read-only file CHANNEL (FILE-TO-TTY) never calls the
observer (ADR-0055 amendment). The run guard also fails on a file CHANNEL
left open at the end of a run. Unit tests: `tests/m4_scenario_runner.rkt`'s
test submodule.

*Death question and declared QUIT endings (ADR-0062 amendment, M4 Phase 2;
opt-in, today only the three death scenarios).* JIGS-UP's question `Do you
want me to try to patch you?` is printed without CRLF and answered through
YES/NO's terminal READSTRING, with no `>`. A scenario declares such entries
with `#:entry-prompts` (entry index -> prompt text; the reference records the
same `entry_prompts`, checked by the capture against a YES/NO wrapper in the
diagnostic): the head of such an entry ends after that text, and no counted
`>` may lie before it. The count stays strict: a prefix whose last observed
entry is e holds one `>` per entry 0..e that is not declared, plus one for
the READSTRING that dies at end of input (always RDCOM's `>`, as it follows
the empty command); without declarations this is k + 2 as before.
A scenario also declares the prefixes whose run ends by the game's own QUIT
(`#:quit-prefixes`, with `#:quit-open-records`): the reference records every
prefix's native ending from its stderr (`endings`: end of input =
`Error: Unexpected EOF`, QUIT = empty) and the declaration must equal it.
For a declared quit prefix the run must end with the host loop's `'quit`
outcome and no MDL ERROR (never input exhaustion or a strict failure), leave
exactly the input after the quitting answer unread, and have recorded
exactly the declared OPENs (RECORD's denied `READB`/`PRINT` of MDL/ZORK.LOG,
ADR-0055); every other run must still end by D3 with no OPEN recorded, and
the no-write guard holds for all. The end checkpoint of a quit prefix is the
reference's state at QUIT (taken in a QUIT wrapper). In single-run mode the
run is observed at entries 0..q (q = n, or the entry whose answer quit) and
compared at its own end (QUIT or end of input) with T1 and end checkpoint n;
every declared quit prefix below n is re-run per prefix (it never meets the
end of input that single-run turn k stands for). Natively a quitting run
appends a line to MDL/ZORK.LOG in its game copy; this runtime writes no file
(ADR-0055; ADR-0048 for SAVE-IT's MADADV.SAVE), and RECORD prints nothing,
so the transcripts are identical. An end of input inside YES/NO is not a
quit by itself: YES/NO's READSTRING returns 0 and the stale first character
of INBUF answers (grue prefixes: `n` of `north`, a refusal and QUIT;
troll-death prefix 19: `w` of `wait`, a yes).

*End-of-input tails.* A native prefix-k run ends with input exhaustion: RDCOM
reads an empty line, prints `Beg pardon?`, the demons run, a prompt follows,
and the next READSTRING dies. From the reference alone the runner classifies
each prefix k < n as *standard* when that tail is exactly `Beg pardon?\n>` and
its end checkpoint equals its READSTRING-entry checkpoint (after the
scenario's declared, reference-verified `#:eof-transform`: parser-ambiguity
declares that the empty command empties LEXV and sets PARSE-WON false). Every
non-standard prefix is re-run by the per-prefix protocol (a reboot): today
sword-glow k = 0 and troll-combat k = 0 (the first empty turn disarms
SWORD-DEMON) and mirror-bat k = 33 (the sword glows brighter on the empty
turn).

*Coverage lost by the single-run mode, stated exactly.* For each standard
prefix k < n this runtime's own reply to an end-of-input empty command at the
state of turn k is not executed. That turn is not just a reply: after
`Beg pardon?` RDCOM runs the DEMONS loop (77rooms.mud:642-647), so SWORD-GLOW
and ROBBER (whose `<PROB 30>` draws RANDOM) run there; FIGHTING and CLOCKER
do not (PARSE-WON is false). What the reference evidences about the native
turn differs by scenario. Where `end_checkpoints` were recorded (sword-glow,
troll-combat, parser-ambiguity, cyclops-room, mirror-bat, strange-passage)
it shows the reply is exactly `Beg pardon?\n>` and no compared field changed
(or exactly the declared transform). For house-cellar, mailbox-drop,
orphan-prompt and top-parser it shows only the reply text: their end
checkpoint k falls back to the entry checkpoint, so the state half of the
classification is vacuous there, and their native end-of-input state is
evidenced only at k = n. No reference records the RANDOM draws of a
prefix's end-of-input turn. The same RDCOM empty-input branch (`Beg
pardon?`, 77rooms.mud:641) still runs in this runtime at k = n of every
scenario, in every reboot, and mid-run for parser-ambiguity's empty (`""`)
command; its blank command (`"   "`, INPLEN 3) takes the EPARSE branch
instead (77rooms.mud:620, `Huh?`). Second, a checkpoint field whose read
evaluates allocating game code is never read mid-run, because the logical
storage ledger it charges is game-visible (DIVERT-AGC/GC timing, ADR-0044):
the scenario declares it with `#:end-only-keys` and a `#:turn-checkpoint`
without it, and it is compared only after end of input (single-run k = n,
reboots, per-prefix). Today that is `lit` (the game's `LIT?` reaches LFCN,
which evaluates a FUNCTION form) in house-cellar and parser-ambiguity. A read
at a READSTRING entry that changes the RANDOM state, the storage ledger, the
session output or the record of signalled MDL errors fails with kind
`run-guard`; other mutation by a read (interning a new ATOM, game code that
sets state) is not observed, so checkpoint functions must stay pure reads of
existing names (since #199 `mdl-session-global`, `mdl-session-call`'s name
and the runner's `existing-atom` resolve names without interning;
`mdl-session-atom` still interns a missing name, and the scenario tests use
it only for names that exist, such as `ATOM`, `FIX` or `NOFFSET`) (as all twenty-four do: pure SUBRs, and FIND-OBJ/FIND-ROOM on IDs that
exist). Coverage gained: the per-turn
checkpoints at READSTRING entry (the newer per-prefix tests compared only
end checkpoints) and the one-READSTRING-per-command check.

*The thief's end-of-input move (M4 Phase 3).* The Phase 3 checkpoint
(`tests/m4_timers_checkpoint.rkt`) reads the ROBBER demon's HROOM, which the
demon changes on every turn, the end-of-input turn included. With that field
almost every shorter prefix would have a non-standard end checkpoint
and be re-run (one boot each). thief-robbery classifies with it (21 boots in
single-run mode). treasure-deposit, cure-recovery and lamp-burnout declare
`#:eof-classification-ignore-keys '(robber_hroom)` (ADR-0062 amendment): the
field is left out only of that classification, and is still compared at
every READSTRING entry, at the single run's end, in reboots and in
per-prefix mode. Lost coverage, precisely: for those prefixes the thief's
move during the skipped end-of-input turn is not executed by this runtime
there; the same ROBBER demon code runs at every regular turn of the single
run and is compared there through HROOM (and in per-prefix mode at every
prefix's end of input). Rendering: the thief's walk reaches the room whose
RID is `!` (NULEXIT's FIND-ROOM), which PRIN1 prints as `\!`; the checkpoint
renders that one escaped PNAME and fails strictly on any other unsafe one.
The Phase 3 references keep each Dkk case's log as its sha256 and size
(`diag_logs`): their last checkpoints are `end_checkpoints`, and the logs
grow with k.

*Beyond the house (M4 Phase 3b, S14).* match-clock, boat-river, dam-sluice
and maint-leak use the "dam" and "boat" checkpoint profiles
(`tests/m4_dam_checkpoint.rkt`, `tests/m4_boat_checkpoint.rkt`: the timers
fields plus the dam flags, the Maintenance Room, the leak and match clocks,
the boats, the pump and the winner's vehicle) and declare
`#:eof-classification-ignore-keys '(robber_hroom)` like the Phase 3
scenarios. dam-sluice (`make test-m4-dam-sluice`) and maint-leak
(`make test-m4-maint-leak`) enter the Maintenance Room, whose action
MAINT-ROOM declares the undefined type PRSOBJ; they became gated scenarios
with the #98 ADR amendment (#193, INV-11 fixed: an attached declaration's
TYPE name still undefined when checked is not enforced). They replace the
retired XFAIL `make xfail-m4-dam-frontier`; its native key-turn assertions
moved into the two tests. Evidence: [DAM-CLOCKS.md](evidence/M4/DAM-CLOCKS.md),
[S14-PRSOBJ-DECL.md](evidence/M4/S14-PRSOBJ-DECL.md).

*The puzzles beyond the house (M4 Phase 3c).* coal-machine (`make
test-m4-coal-machine`) and gas-room (`make test-m4-gas-room`) use the
"puzzles" checkpoint profile (`tests/m4_puzzles_checkpoint.rkt`: the boat
fields plus the balloon, its receptacle and clocks BINT and BRNIN, the
rope, torch, glacier and dome flags, the coal-mine basket (TBASK, FBASK,
CAGE-TOP), coal, machine, diamond, screwdriver, LIGHT-SHAFT, EMPTY-HANDED,
the candles and CNDIN, the bracelet) and declare
`#:eof-classification-ignore-keys '(robber_hroom)`; gas-room also declares
the death question at READSTRING entry 58 (`#:entry-prompts`).
balloon-ledge (`make test-m4-balloon-ledge`, `tests/historical_balloon_ledge_test.rkt`)
uses the same profile and declares `#:eof-classification-ignore-keys
'(robber_hroom)`. It became a gated scenario with the #196 amendment
(INV-12 fixed: attached `#DECL`s are not enforced, so BALLOON's `(PRSO)
<OR OBJECT DIRECTION>` no longer stops the `board basket` turn on the
`#FALSE ()` CLOCK-DEMON leaves in PRSVEC). It replaces the retired XFAIL
`make xfail-m4-balloon-frontier`; its native key-turn assertions moved into
the new test. Evidence: [PUZZLES.md](evidence/M4/PUZZLES.md),
[S16-ATTACHED-DECL.md](evidence/M4/S16-ATTACHED-DECL.md).

*The thief fights (M4, combat.thief).* thief-fight (`make
test-m4-thief-fight`, `tests/historical_thief_fight_test.rkt`) uses the
"thief" checkpoint profile (`tests/m4_thief_checkpoint.rkt`: the timers
fields plus the thief's OCAPAC, FIGHTBIT and STAGGERED bits, the stiletto's
OROOM and OCAN, the chalice's OROOM and TAKEBIT, the ROBBER demon's HACTION),
declares the death question at READSTRING entry 28 (`#:entry-prompts`) and
`#:eof-classification-ignore-keys '(robber_hroom)`. The route is
strange-passage's first 25 commands, `up` into the Treasure Room (its room
action brings the thief whatever the seed) and two `kill thief with sword`;
the thief kills the hero. Single-run: 3 boots (prefixes 28 and 29 re-run).
Evidence: [THIEF-FIGHT.md](evidence/M4/THIEF-FIGHT.md).

*Diagnostic stdout hashes.* In every M4 reference, the diagnostic runs'
(X1, Dkk) `stdout_sha256` is the hash of the raw native stdout. That stdout
echoes the disposable `$TMPDIR` log path, and the stored `stdout_raw` has the
path normalised. So the two do not match for those cases. This is not
corruption, and the runner never uses diagnostic stdouts. The P/T1/T1b
transcripts it compares contain no path, and their hashes are re-checked.

**Per-prefix mode** (`M4_SCENARIO_MODE=per-prefix`; `make
m4-scenarios-per-prefix` runs all twenty-six; not on CI's default path). The
pre-runner protocol through the same module: one boot per prefix k = 0..n
with only k commands; the whole output equals the native prefix-k stdout and
the state after end of input equals the reference end checkpoint k
(`end_checkpoints` when recorded, otherwise diagnostic checkpoint k, as
before).

**Failures.** Both modes report the earliest failing k (single-run: the
single run's earliest failing turn, then the reboots below it). Before the
test fails (non-zero exit) the runner writes
`artifacts/scenario-divergence/<scenario>-<mode>.json` (directory overridable
with `M4_SCENARIO_DIVERGENCE_DIR`; uploaded by the reference workflow): mode,
`earliest_failing_k`, `command_at_k` (the last command consumed), kind
(`transcript`, `checkpoint`, `run-guard`, `timeout`, `scenario-check`),
stage, message, `last_k_reached`, the offset of the first differing byte with
200 bytes of expected and actual context, and the checkpoint field diffs. A
passing run removes a stale report of the same scenario and mode.

**Guards and watchdog.** Every game run (both modes, the reboots and the
load-only sections) is guarded while the game thread runs; the checkpoint
reads after a run and the load-only sections' later MDL calls run in the test
thread, outside the guard, watchdog and fake sleeper, as before the runner: no file write or delete (attributed to the
turn during which it happened), an empty temporary cwd, unchanged game
directory hashes, no open RECORD channel, and SLEEP's recording host sleeper
never called under the fixed clock. A whole-scenario wall-clock limit
(`M4_SCENARIO_TIMEOUT`, default 900 s single-run, 3600 s per-prefix) and a
no-progress limit between READSTRING entries (`M4_SCENARIO_TURN_TIMEOUT`,
default 120 s, boot included) stop the game thread and fail with kind
`timeout`, the earliest failing k (the turn being processed) and the last k
reached.

Reproduce:

```sh
export PLTCOLLECTS=":$PWD" TMPDIR=/tmp
make test-m4-mirror-bat                          # single-run (default)
M4_SCENARIO_MODE=per-prefix racket tests/historical_mirror_bat_test.rkt
make test-m4-grue-refusal                        # declared QUIT ending
make m4-scenarios-per-prefix                     # all twenty-six, per-prefix
raco test tests/m4_scenario_runner.rkt           # runner unit tests (also in make test)
```

## M3 SMOKE_PARITY check (S10, 2026-11-23)

`make m3-check` (`scripts/m3_check.py`) runs, in order, `sources`,
`test-m3-saveit`, `test-m3-clock-seed`, `test-m3-interactive`, the comparator
unit tests (`tests/test_smoke_parity.py`), the strict comparison of this
runtime's fixed-clock run (`scripts/m3_house_boot_run.rkt`) with the committed
Confusion record `docs/evidence/M3/house-boot-reference.json` (the schema-3
reference promoted 2026-11-23; the schema-2 approved candidate
`house-boot-candidate.json` is kept as the historical baseline and compared
with it in `tests/test_smoke_parity.py`), and, when
`mdli` and `gcc` exist, a fresh native capture in a disposable copy compared
with both. Without them that last stage is NOT RUN, never PASS
(`M3_NATIVE=require` makes it a FAIL; `make m3-native-parity` runs only the
native part). Every comparison uses the single comparator
`scripts/smoke_parity.py` (ADR-0053): only D1 and D2 are tolerated, and the
candidate must end by D3 input exhaustion. The report goes to
`artifacts/m3/m3-check.json`, with logs in `artifacts/m3/logs/`. The
comparator unit tests are part of `make test-python` and need neither Racket
nor mdli. See [S10-SMOKE-PARITY.md](evidence/M3/S10-SMOKE-PARITY.md).

## M3 branch-stack targets (2026-11-23 reconciliation)

On the stack head (PR #141) the M3 make targets are `m3-source-progress`,
`test-m3-andq`, `test-m3-historical-gc`, `test-m3-start-back` (direct-START
XFAIL at TENEX?), `test-m3-saveit` and `test-m3-interactive` (scoped
INITIALIZED/INTERACTIVE evidence; see
[S7](evidence/M3/S7-INTERACTIVE.md)). The `make test-m3-start-random` target
named in the RANDOM checkpoint below was replaced by `test-m3-start-back`
and no longer exists. Since #141's review fixes (8e3d103) the reference
workflow runs `test-m3-saveit` and `test-m3-interactive`, and the smoke
workflow runs the shared `make test-python` (PLAN WP1 F1). `make m3-check` (S10) is described above.

## M3 BACK follow-up checkpoint (2026-11-22)

`tests/back_test.rkt` covers manual and pinned reference array BACK
semantics without upstream fixtures. `make test-m3-start-back` requires
`make sources`, checks all 1,229 original forms and zero skips, then
records the known direct-START XFAIL at TENEX? in `77rooms.mud:298`.
The required Native Confusion reference workflow runs this target after
source preparation. See [BACK-CONTIN.md](evidence/M3/BACK-CONTIN.md).

## M3 RANDOM follow-up checkpoint (2026-11-22)

`tests/random36_test.rkt` uses temporary session roots and belongs to the
source-independent Racket suite. `make test-m3-start-random` runs only after
`make sources` and asserts the unchanged 1,229-form load and known XFAIL
frontier at BACK in `77rooms.mud:297`. The required Native Confusion
reference workflow runs this target after source preparation. Pinned
RANDOM observations and the 36-bit negative-seed deviation are in
[RANDOM-START.md](evidence/M3/RANDOM-START.md).

## M3 source-load review checkpoint (2026-11-22)

`TMPDIR=/tmp make test` is source independent: terminal CHANNEL tests create
temporary source roots and the historical GC handler test is excluded. The
required Native Confusion reference workflow runs `make sources`, then
`make m3-source-progress` and `make test-m3-historical-gc`; the latter also
depends on `sources` locally and fails if any pinned file is missing. It
asserts the complete 1,229-form load, zero skips, and all 13 files in order.
Use `TMPDIR=/tmp make m2-check` for the existing M2 and native reference
regression. The scope and current START failure are recorded in
[WIP-SOURCE-LOAD.md](evidence/M3/WIP-SOURCE-LOAD.md).

## M3 interrupt foundation checkpoint (2026-11-22)

Issue #104 adds `tests/interrupt_dispatch_test.rkt` to the Racket suite.
Run `TMPDIR=/tmp raco test tests/interrupt_dispatch_test.rkt
tests/event_registration_test.rkt`, `TMPDIR=/tmp make test`,
`TMPDIR=/tmp make m2-check`, and `TMPDIR=/tmp make m3-source-progress`.
The focused deterministic event source exercises priority, FIFO pending
delivery, removal, disable/enable, interpreted callback values, exception
cleanup, and session isolation. It is not evidence of a real GC source.
The loader's underlying exit remains 1 at `EVENT "GC"`; consult
[INTERRUPT-FOUNDATION.md](evidence/M3/INTERRUPT-FOUNDATION.md).

## M3 user EVENT/HANDLER registration checkpoint (2026-11-21)

Issue #102 adds `tests/event_registration_test.rkt` to the Racket suite.
Run `TMPDIR=/tmp raco test tests/event_registration_test.rkt`, `make test`,
`make m2-check`, and `make m3-source-progress` against locked sources.
The source target exits 0 for a partial measurement and records the
underlying loader exit 1 at `EVENT "GC"`. Native Confusion stubs these
operators, so the manual and strict unsupported paths define this slice.
See [EVENT-REGISTRATION.md](evidence/M3/EVENT-REGISTRATION.md).

## M3 duplicate attached declaration checkpoint (2026-11-21)

Issue #100 adds `tests/duplicate_decl_test.rkt` to the Racket suite.
Run `TMPDIR=/tmp raco test tests/duplicate_decl_test.rkt
tests/declaration_test.rkt`, `make test`, `make m2-check` and
`make m3-source-progress` against locked sources. The last target records
the underlying loader exit 1 and source frontier despite its own exit 0.
Native probes and frozen source results are in
[DUPLICATE-DECL.md](evidence/M3/DUPLICATE-DECL.md).

## M3 deferred TYPE atom checkpoint (2026-11-21)

Issue #98 adds `tests/deferred_decl_type_test.rkt` to the Racket suite.
(Issue #193 later amended its call-time rule: a still-undefined attached
TYPE name is not enforced; the same file covers the amendment. See
[S14-PRSOBJ-DECL.md](evidence/M4/S14-PRSOBJ-DECL.md).)
Run `TMPDIR=/tmp raco test tests/deferred_decl_type_test.rkt
tests/declaration_test.rkt`, `make test`, `make m2-check` and
`make m3-source-progress` against locked sources. The last target measures
the partial load and writes the underlying loader exit 1 to its report.
Native probes and frozen source results are in
[DEFERRED-DECL-TYPE.md](evidence/M3/DEFERRED-DECL-TYPE.md).

## M3 NTH declaration checkpoint (2026-11-21)

Issue #96 adds `tests/nth_decl_test.rkt` to the Racket suite. Run
`TMPDIR=/tmp raco test tests/nth_decl_test.rkt` for focused repeated
Pattern, malformed-count, large-count, attached FUNCTION and NEWTYPE checks.
Run `make test`, `make m2-check`, then `make m3-source-progress` against the
locked upstream checkout. The last command exits 0 for a valid partial-load
measurement: inspect `artifacts/m3/source-progress.json` for the underlying
loader exit 1 and first failure. Native probes and frozen source results are
in [NTH-DECL.md](evidence/M3/NTH-DECL.md).

## M3 `%` read-time evaluation checkpoint (2026-11-21)

Issue #94 adds `tests/percent_read_test.rkt` to the explicit Racket
suite and a validator regression in `tests/test_m3_source_progress.py`.
The focused Racket test initially exited 1 because the first `%` made
the load fail; after two independent review corrections it exits 0
with 40 focused checks. The 22 clean pinned Confusion cases and eight
deliberate error observations are saved in
`evidence/M3/percent-read-*-reference.json`. Run:

```bash
TMPDIR=/tmp raco test tests/percent_read_test.rkt
make test
make m2-check
make m3-source-progress
```

The final target validates 188 original forms and zero skips but does
not certify a complete load. Its underlying loader exits 1 at the NTH
declaration Pattern in `77act1.mud` expression 10. A `read-eval`
failure is now a distinct allowed report stage. See
[`PERCENT-READ.md`](evidence/M3/PERCENT-READ.md).

## M3 `!\` CHARACTER checkpoint (2026-11-21)

Issue #92 adds `tests/space_character_test.rkt` with 12 focused
reader and runtime checks. Its first run exited 1 because the reader
made a SEGMENT; after implementation it exits 0. Five native Confusion
cases confirm the CHARACTER value and code. `make test` exits 0 with
1,160 Racket and 22 Python tests; `make m2-check` exits 0;
`make m3-source-progress` exits 0 with 157 completed, zero skipped
original forms. This source slice advances the failure location within
expression 23, but the completed-form count stays 157. The full loader
itself exits 1 at `%<STRING <ASCII 10>>` in `81tell-repl.mud`.
See [evidence](evidence/M3/SPACE-CHARACTER.md) and
[`source-progress-space-character.json`](evidence/M3/source-progress-space-character.json).

## M3 positional declaration metadata checkpoint (2026-11-21)

Issue #90 adds `tests/function_decl_metadata_test.rkt` with 13
focused checks. Its first run exited 1 at `expected atom-list/pattern
pairs`; after implementation it exits 0. Four clean and five
deliberately mismatched pinned Confusion cases establish that a
positional RSUBR-style declaration attached to FUNCTION is accepted
but not enforced. `make test` exits 0 with 1,148 Racket and 22
Python tests; `make m2-check` exits 0; `make m3-source-progress`
exits 0 with 157 completed, zero skipped original forms. The full
loader itself exits 1 at `!\ ` in `81tell-repl.mud` expression 23.
See [evidence](evidence/M3/FUNCTION-DECL.md) and
[`source-progress-function-decl.json`](evidence/M3/source-progress-function-decl.json).

## M3 custom WORD literal checkpoint (2026-11-21)

Issue #88 adds `tests/pstring_literal_test.rkt` with 14 focused
reader, runtime, AUX default and strict-error checks. Its first run
exited 1 after the parser split `#PSTRING 0` into two atoms. After
implementation it exits 0. `make test` exits 0 with 1,135 Racket
and 22 Python tests; `make m2-check` exits 0;
`make m3-source-progress` exits 0 with 144 completed, zero skipped
original forms. The full loader itself exits 1 at a function-style
declaration in `81tell-repl.mud` expression 10. See
[evidence](evidence/M3/PSTRING-LITERAL.md) and
[`source-progress-pstring-literal.json`](evidence/M3/source-progress-pstring-literal.json).

## M3 `%<>` read macro checkpoint (2026-11-21)

Issue #86 adds `tests/percent_empty_test.rkt` with eight focused
checks. Its first run exited 1 at an unsupported percent data node;
after implementation it exits 0. Six native Confusion probes cover
TYPE, truth, identity and source-shaped use. `make test` exits 0 with
1,121 Racket and 22 Python tests; `make m2-check` exits 0;
`make m3-source-progress` exits 0 with 136 completed, zero skipped
original forms. The full loader itself exits 1 at a three-element
typed AUX formal in `81tell-repl.mud` expression 2. See
[evidence](evidence/M3/PERCENT-EMPTY.md) and
[`source-progress-percent-empty.json`](evidence/M3/source-progress-percent-empty.json).

## M3 APPLICABLE declaration checkpoint (2026-11-21)

Issue #84 adds `tests/applicable_decl_test.rkt`: 16 focused checks for
callable and noncallable values, OR and structured Patterns, attached
declaration checking, and strict unknown types. Its first run exited 1
at unknown APPLICABLE; after implementation it exits 0. `make test`
exits 0 with 1,113 Racket and 22 Python tests; `make m2-check` exits 0;
`make m3-source-progress` exits 0 with 112 completed, zero skipped
original forms. The full loader itself exits 1 at the `%<>` data
construct in `77makstr.mud` expression 6. See
[evidence](evidence/M3/APPLICABLE-DECL.md) and
[`source-progress-applicable-decl.json`](evidence/M3/source-progress-applicable-decl.json).

## M3 quoted OPTIONAL default checkpoint (2026-11-21)

Issue #82 adds focused `DEFINE`/`DEFMAC` binding tests in
`tests/quoted_optional_test.rkt` against six pinned Confusion cases.
`make test` exits 0 with 1,097 Racket checks and 22 Python tests;
`make m2-check` exits 0 with G3, primitive probes and five-turn native
capture; `make m3-source-progress` exits 0 and reports 87 completed,
zero skipped original forms. The full loader itself exits 1 at the
`APPLICABLE` declaration in `77defs.mud` expression 78. See
[evidence](evidence/M3/QUOTED-OPTIONAL.md) and
[`source-progress-quoted-optional.json`](evidence/M3/source-progress-quoted-optional.json).

## M3 eager AND? checkpoint (2026-11-21)

Issue #80 implements AND? as a SUBR with all arguments evaluated before
truth selection. `make test` passes 1,086 Racket and 22 Python checks.
`make test-m3-andq` loads a SHA-verified original-source prefix and
asserts all five MSETG globals from `77defs.mud` expression 28;
`make m3-source-progress` now runs that regression and reports 70
completed forms with zero skipped before the quoted OPTIONAL default
failure in expression 61. See [AND? evidence](evidence/M3/ANDQ.md) and
[`source-progress-andq.json`](evidence/M3/source-progress-andq.json).

## M3 GDECL checkpoint (2026-11-21)

Issue #78 implements source-data GDECL and SETG declaration checking.
After `make reference-build`, run `make test`, `make m2-check`, and
`make m3-source-progress`. `make test` passes 1,077 Racket and 22 Python
checks. The unchanged loader completes 37 forms with zero skips and
stops at original `AND?` in `77defs.mud` expression 28. Pinned
Confusion's GDECL is an explicit no-op; this manual/reference deviation
is supported by ten native cases in `evidence/M3/gdecl-reference.json`.
See [GDECL evidence](evidence/M3/GDECL.md) and
[`source-progress-gdecl.json`](evidence/M3/source-progress-gdecl.json).

## M3 NEWTYPE declaration checkpoint (2026-11-21)

After `make reference-build`, run `make test`, `make m2-check`, and
`make m3-source-progress`. The issue #76 branch stores and checks the
manual's optional NEWTYPE declaration Pattern and enables the original
`77defs.mud` three-argument form. The unchanged loader now completes
36 forms with zero skips, stopping at unassigned `GDECL` in expression
27. The native Confusion reference discards the Pattern, a documented
runtime deviation; its seven clean and six deliberate-error cases are in
`evidence/M3/newtype-decl-*`. See [M3 NEWTYPE evidence](evidence/M3/NEWTYPE-DECL.md)
and [`source-progress-newtype.json`](evidence/M3/source-progress-newtype.json).

## M3 first original-source correction (2026-11-21)

Run `make test`, `make m2-check`, and `make m3-source-progress` after
`make reference-build`. On the issue #75 branch these exit 0: 1,046
Racket checks, 22 Python tests, 58 bounded G3 assertions, 12 native
primitive probes, five reference turns, 36 parsed historical text files,
and 26 unchanged original-source forms with zero skips. The full loader
itself exits 1 at `77defs.mud` expression 17, three-argument NEWTYPE;
the source-progress target exits 0 because this is an accurately reported
partial advance. See [M3 slice evidence](evidence/M3/EMPTYQ.md) and
[`source-progress-emptyq.json`](evidence/M3/source-progress-emptyq.json).
Confusion `EMPTY?`, `LENGTH?`, `ASSIGNED?` and `ROOT` cases have separate
clean and deliberate-error corpus files in `evidence/M3/`.

## Current M2 mainline checkpoint (2026-11-21)

The [mainline gate](evidence/M2/MAINLINE-GATE.md) passes at integrated
code baseline `7d34195`. Run `make reference-build` once, then
`make m2-check` for doctor, locked sources, reader sweep, offline tests,
historical original-definition probes, G3, native primitive probe and
five-turn capture. On that baseline the target exits 0 with 986 Racket
checks, 13 Python tests and 59 G3 assertions. The direct comparison of
the freshly rebuilt native capture to the approved M0 golden exits 2
solely for Confusion's build timestamp; a comparison with only that line
normalized finds zero mismatches and the game SHA matches. This does not
compare a Racket game transcript. The complete original loader separately
exits 1 at EMPTY? after 24 forms. Issue #73 has now decoupled the fixed
24-form expectation from all M2 tests. On the issue #73 branch the same
target exits 0 with 986 Racket checks, 22 Python tests and 58 G3
assertions from a bounded original-source prefix. The full unchanged
entry is measured by `make m3-source-progress`; its validator fails on
fewer than 24 completed forms, skipped execution, changed accepted prefix,
wrong file order, malformed diagnostics or false completion. See
[`SOURCE-PROGRESS.md`](evidence/M3/SOURCE-PROGRESS.md). The native
reference CI job runs this source-progress target after G3.

## Earlier M2 branch checkpoint (2026-11-20)

Run `make test` for the offline Racket and Python suites,
`make test-historical` for hash-verified original definitions, and
`make test-m2-g3` for the same-session G3 gate. The latter now exits 0
with 59 assertions on `feat/m2-mapf`; the exact source hashes, reference
cases, and distinct full-loader EMPTY? barrier are in
[`G3-GATE-MAPF.md`](evidence/M2/G3-GATE-MAPF.md). Focused MAPF controls,
interpreted FUNCTION application, TYPE?, and startup OBLIST association
cases are in [`MAPF.md`](evidence/M2/MAPF.md). `make test` passes 958
Racket checks and 13 Python tests. The native reference job
provisions pinned sources and runs G3; the fast smoke job remains offline.
M2 mainline acceptance remains pending.

On `feat/m2-indirect-apply`, issue #69 adds 15 clean native APPLY/computed
FORM cases and nine separate deliberate errors; see
[`INDIRECT-APPLY.md`](evidence/M2/INDIRECT-APPLY.md) and the
[requirements matrix](evidence/M2/REQUIREMENTS-AUDIT.md). `make test`
passes 986 Racket and 13 Python checks; the historical target and G3
still pass. `make m2-check` runs the full local technical acceptance
sequence after `make reference-build`. It writes the source sweep to
`artifacts/m2/reader-sweep.json`, preserving the frozen M0 evidence file.
Review, authorization, required CI and verification on `main` are separate
milestone gates.

## Earlier M2 D5 and G3 checkpoints (retained for provenance)

On `feat/m2-atom-props`, `make test` runs 868 Racket checks and 13 Python
tests, including `tests/atom_props_test.rkt` (65 focused checks).
`make test-historical` verifies the 23 assertion original VFLOAD and 20
assertion original DECL probes. D5 reference cases are in
`evidence/M2/atom-props-{cases,reference}.json` and the corresponding
`atom-props-error-*` files; independent review cases are in
`atom-props-review-*` and four clean `character-review-*` cases. The
independent local final-head review and SUBR FIX-indicator regressions are
in [`D5-FINAL-REVIEW.md`](evidence/M2/D5-FINAL-REVIEW.md) and
`d5-final-review-*`.
unchanged `77loadall.mud` load exits 1 after
24 completed expressions at `EMPTY?` in `77defs.mud` expression 15.
M2 G3 has not passed: a separate pre-merge integration run found missing
`N=?` in original MSETG's repeat path (issue #57). Reproduce D5 with `make test`,
`make test-historical`, and the loader command below. Earlier sections
retain their slice-era context.

On the stacked `feat/m2-structural-neq` correction branch, `make test`
adds 13 focused `N=?` checks (879 Racket, 13 Python total). The original
MSETG historical probe is recorded as failing at the next reader gap
`,.FOO`; it is reserved for issue #58, while the D5 historical target
still passes. See [`NEQ.md`](evidence/M2/NEQ.md).

On stacked `feat/m2-computed-global`, `make test` passes 884 Racket checks
and 13 Python tests. `make test-historical` adds a hash-verified original
MSETG first/equal-repeat probe (exit 0); the historical conflicting-repeat
case remains blocked by unassigned `ERROR` and is tracked as G3 FAIL.
Reference inputs and outputs are in `computed-global-*` and the method and
limitations are in [`COMPUTED-GLOBAL.md`](evidence/M2/COMPUTED-GLOBAL.md).

On stacked `feat/m2-error-primitive`, `make test` passes 888 Racket checks
and 13 Python tests; `make test-historical` adds the exact original MSETG
conflicting-repeat assertion. The deliberate Confusion `ERROR` probes exit
the harness with status 1 because the subsequent `<QUIT>` is read in the
reference's error-level REPL; their `*ERROR*` outputs are retained in
`error-reference.json`. This is a tested error path, not a clean-success
probe. See [`ERROR.md`](evidence/M2/ERROR.md).

`make test-m2-g3` on `feat/m2-g3-current` exits 2 deliberately after 48
passing same-session assertions. Original MSETG paths pass; original
PSETG reaches unassigned `MEMQ` after observable side effects. The
full source chain still stops at `EMPTY?` after 24 expressions.
See [`G3-GATE.md`](evidence/M2/G3-GATE.md); issue #63 tracks MEMQ.

After issue #63's MEMQ correction, `make test` exits 0 (903 Racket
checks, 13 Python), and `make test-historical` exits 0 (VFLOAD 23,
DECL 21, MSETG and PSETG original-source probes). `make test-m2-g3`
exits **2** after 52 passing observations because original `FLAGWORD`
reaches missing `MAPF`; pinned Confusion returns `1` for that call.
See [`MEMQ.md`](evidence/M2/MEMQ.md) and the updated G3 report.

The M2 G0 audit is reproducible with
`racket scripts/audit_source_readiness.rkt --output artifacts/m2/source-readiness.json`.
Its JSON separates independent compile probes from sequential execution
probes; `PASS` for the command means the audit completed, not that source
execution succeeded. See [`SOURCE-READINESS.md`](evidence/M2/SOURCE-READINESS.md)
for file hashes, first failures, baseline commands, and the Racket 7.9/8.10
check-count investigation.

The G1 loader suite is `raco test tests/loader_test.rkt` and is included in
`make test-racket` and CI. It uses disposable local files under `/tmp` and
checks shared session state, macro/function persistence, nested/repeated
`FLOAD`, partial execution, path containment, cycles, and structured source
errors, including indirect symlink targets and malformed later forms after a
completed prefix. Review regressions also cover a symlink target with `..`
after another symlink, consecutive parent components in a link target, and
session calls to compiled, interpreted, generated,
and macro definitions. The local CLI can be run with
`racket scripts/mdl_load.rkt --source-root ROOT --entry FILE --report REPORT`;
it exits nonzero on actual source execution failure and writes JSON in both
cases. See [`SOURCE-LOADER.md`](evidence/M2/SOURCE-LOADER.md) for reference
probes, exact pinned-source run and known deviations.

The G2 source-backed probe is `make test-historical`, which first verifies
the pinned source checkouts and then runs
`racket tests/historical_vfload_test.rkt`. It verifies the actual
`77loadall.mud` SHA256, copies exact bytes into a disposable authorized root,
loads only its first definition with a PARTIAL report, invokes `VFLOAD`, and
checks output, return, global state and invalid calls. The native reference
workflow installs `compatibility-lib` for the runtime's `racket/mpair` import
and `rackunit-lib` for its test submodule,
then runs this target after source verification. Its negative-call helper has
a self-check that rejects unexpected success. The first two PR #43 native runs
failed on those missing libraries; see the
[`review evidence`](evidence/M2/HISTORICAL-VFLOAD.md#pr-43-review-follow-up-2026-11-19).
Focused Confusion
evidence is reproducible with
`.venv/bin/python -m scripts.probe_vfload_reference` after the native build.
See [`HISTORICAL-VFLOAD.md`](evidence/M2/HISTORICAL-VFLOAD.md).

## Test layers

1. `make test-racket`: reader, bootstrap compiler, FALSE, atom/OBLIST,
   mutable sequences, type constructors, local/global bindings, the
   documented 36-bit FIX/WORD subset, and scoped M2 execution semantics
   (PROG/REPEAT/RETURN/AGAIN activations and function formals), chapter-14
   `#DECL` declaration checking with `DECL?`, and chapter-7 SEGMENT (`!`
   splice) evaluation with LIST-tail sharing, and chapter-14 structured
   declaration patterns (`<struc [REST ...]>` with bounded traversal), on
   the explicitly supported subset. The target refreshes the linked `#lang mdl` module before tests
   so changed runtime exports are visible. Stale bytecode under the
   gitignored `compiled/` directories produces `instantiate-linket`
   dependency errors after module interface changes; delete those
   directories and rerun.
2. `python -m pytest -q tests/test_harness.py`: source lock, reference
   interchange format, exact comparator and transcript normalization.
3. `racket scripts/mdl_check.rkt ...`: syntax parse coverage on pinned
   historical source. Record file-by-file results; no unsupported syntax skips.
4. `make reference-build`: native Confusion compile (requires GC/libgc-dev).
5. `make reference-capture`: actual game run on pinned 1977 reconstructed save.
6. `make reference-probe`: run isolated Confusion primitive probes through stdin. The native REPL has no prompt; each case ends with `<QUIT>`. Raw output, stderr, and exit code are captured for review.
7. `python scripts/compare_transcripts.py REF CAND`: strict differential
   transcript comparison (once a candidate game engine is available).
8. Future: state diff, randomized test corpus, complete 500-point game, browser.

The M1 gate also runs `tests/integration_test.rkt` for structural
versus identity equality and left-to-right argument evaluation. Three
matching Confusion cases are saved under `docs/evidence/M1/integration-*`.
See `docs/evidence/M1/GATE.md` for the merged gate matrix and exact
commands. This is a semantic micro-runtime gate, not a Zork gameplay gate.

The first M2 slice runs `tests/prog_test.rkt` and a `#lang mdl` fixture for
unnamed PROG auxiliaries and bare RETURN. Focused Confusion cases and expected
errors are under `docs/evidence/M2/prog-*`; see `PROG.md` there for commands,
reference hashes, the deliberately nonzero expected-error probe suite, a
separate Confusion signal-11 crash during auxiliary initialization, and
unsupported activation behavior. These tests do not satisfy the full M2 gate.
Issue #22 adds `module+ test` checks in `mdl/runtime/core.rkt` for activation
identity, ownership, stale-frame rejection, and cleanup on return or error.
Issue #23 adds bounded `tests/equality_cycle_test.rkt` checks so pre-fix
unbounded recursion cannot hang the suite. Confusion timeout and crash cases
are saved separately from successful observations under `docs/evidence/M2/`.
Issue #26 adds `tests/repeat_test.rkt` for unnamed REPEAT and bare AGAIN,
including auxiliary initialization once, PROG restart, nested RETURN,
function ownership, stale-frame rejection, and a 1,000-step stack check.
Focused native inputs and results are under `docs/evidence/M2/repeat-*`.
Issue #28 adds `tests/activation_target_test.rkt` for named PROG/REPEAT,
ACTIVATION/FRAME type reporting, name visibility during auxiliary binding,
explicit RETURN/AGAIN across nested and called functions, and wrong-type or
stale-target rejection. Eleven successful Confusion observations and six
separate error/crash observations are under `docs/evidence/M2/activation-target-*`.
The function-formals slice adds `tests/formals_test.rkt` for OPTIONAL, AUX,
TUPLE, and ARGS sections, in-frame defaults, unassigned optional/aux reads,
TUPLE type/primtype/equality behavior, historical arity error names, and
compile-time rejection of malformed formal lists; binder invariants are in
`mdl/runtime/core.rkt`'s test submodule. Twenty-four successful Confusion
observations and eleven error observations are under
`docs/evidence/M2/formals-*`; see `FORMALS.md` there for the compile-time
validation deviation.
The control slice adds `tests/control_test.rkt` for activation formals
(leading ATOM and `"NAME"`/`"ACT"`), explicit RETURN/AGAIN to a function's
own activation, bare transfers skipping function frames, GO labels and
transfers, and UNWIND cleanup on transfers; frame, GO, and UNWIND
invariants are in `mdl/runtime/core.rkt`'s test submodule. Sixteen
successful Confusion observations and seven error observations are under
`docs/evidence/M2/control-*`; see `CONTROL.md` there for the GO reference
deviation. Issue #139 adds `tests/unwind_raise_test.rkt`: raised errors
(MDL ERROR, host strict errors, non-`exn` raises) propagate unchanged and
run no UNWIND cleanup, while every MDL transfer runs it exactly once
(ADR-0051, `docs/evidence/M3/I139-UNWIND.md`).
The macro slice adds `tests/macro_test.rkt` to `make test-racket` for DEFMAC,
FORM, EXPAND, quoted formals, caller-frame argument evaluation, ARGS/TUPLE,
and an expansion that defines a function. Twenty-five successful Confusion
observations and eight deliberate error observations are under
`docs/evidence/M2/macro-*`; see `MACROS.md` there for commands, hashes,
and reference deviations. The full M2 gate remains open.
The PR #35 review added eleven Racket checks for empty auxiliary LISTs in
interpreted PROG/REPEAT, leading activation names with quoted formals,
runtime-generated definitions, binding order, and duplicate rejection.
Ten focused Confusion observations are saved in `macro-review-cases.json`
and `macro-review-reference.json`; see `MACROS.md` for the failing-then-passing
record. The integrated M2 gate remains open.

## CI toolchain

Both workflows run in the digest-pinned Racket project `8.10-bc` minimal
container. The harness job adds Git for the source-lock Python test and the
Racket packages `compiler-lib`, `rackunit-lib`, and `compatibility-lib` for
`raco make`, RackUnit, and `racket/mpair`. `make test-racket` and the CI job
both call `scripts/test_racket.sh`, keeping one test-file list. The native job
adds Git, G++, Make, Perl, and `libgc-dev`, verifies the locked source commits,
then builds and captures Confusion. The CI runner still downloads Python
dependencies and the listed Racket libraries on each job. See
[`CI-SETUP.md`](evidence/M2/CI-SETUP.md) for exact runs, timing, alternatives,
and limits. The CI run checks reference execution; it does not establish
Racket gameplay parity.

## Frozen 1977 baseline

The archived MIT source omits some components required to run the game.
`heasm66/mdlzork` supplies a patched reconstruction and a prebuilt
`SAVEFILE/ZORK.SAVE` image; this is **not** the original archival binary.
A Confusion baseline is independently verified only when its build and
interactive command playback succeed.

Commands:

```bash
make sources
make reference-build
python scripts/reference_runner.py capture \
  --scenario tests/scenarios/house.json \
  --output artifacts/reference/house.json
```

The runner uses a PTY because the original reader expects terminal behavior.
It waits for a `>` prompt. Timeouts, unexpected early exits, and missing
binaries are failures, not passing tests. If the prompt protocol differs on
some platform, fix the PTY bridge with documented, tested input handling.
The M0 baseline was built and captured locally and in CI; see the M0 report.

## Transcript JSON schema v1

```json
{
  "schema_version": 1,
  "engine": "confusion-patched-1977",
  "scenario": "house-smoke",
  "initial_output": "...",
  "complete": true,
  "commands": [
    { "input": "look", "output": "...", "prompt_returned": true }
  ]
}
```

Reference captures additionally record interpreter image SHA256, game image
SHA256, timestamp, exit status, and errors. A Racket candidate must produce
identical `scenario`, command order, initial output, and per-command output
fields, plus `complete=true`; the `engine` and binary hashes may differ.
Future captures can include read-only `state` snapshots for deeper tests.

### Normalization

The current reference runner removes PTY ANSI SGR/control sequences matching
`ESC [ digits/semicolon <letter>` and normalizes CRLF/CR to LF. It does **not**
strip spaces, remove prompt text from responses (beyond the consumed `>`),
reword descriptions, ignore score differences, or normalize random behavior.
Any further normalization must be explicit and reviewed, with a negative test.

### Golden approval and evidence

Do NOT auto-update goldens when assertions fail. Review the output manually,
record the SHA256 and captured source commits, and only then copy a curated
fixture to `docs/evidence/<milestone>/`. Failed capture JSON belongs in
`artifacts/` and must not be treated as truth. Avoid including private data,
credentials, or host paths in published evidence.

M0's locally reviewed and maintainer-approved fixture is
`docs/evidence/M0/house-golden.json`; hashes, exact command sequence, output
review, timestamp limitation, and PTY exit behavior are in
`docs/evidence/M0/REPORT.md`. The second observed capture matched the first
except for `captured_at`. Rebuilding native Confusion changes its banner's
compile timestamp and thus the exact `initial_output` field.
Approval was given in the Codex conversation on 2026-11-17 for the fixture
with SHA256 `ef270218760101039e499e3dd2b47834cd080f432209822db691fd936d70f7fc`.

## Cross-engine limitations

Random NPC actions, runtime timing, and historical save/restore features may
produce legitimate nondeterminism. Deal with that through controlled seeds,
instrumentation, or scenario design rather than weakening strict comparisons.
The earliest endgame is incomplete in some variants; the playable December
1977 reconstruction is documented as a 500-point game.
