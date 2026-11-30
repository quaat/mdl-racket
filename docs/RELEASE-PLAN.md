# Release development plan — MDL-Racket v0.1.0

Prepared 2026-11-30, after the M4 acceptance. Epic: #214. This file
refines workstream A of [POST-M4-PLAN](POST-M4-PLAN.md) into stages, work
items and acceptance criteria. The release acceptance mechanism is
[ADR-0066](DECISIONS.md#adr-0066-release-acceptance-is-separate-from-m4-and-bound-to-a-reviewed-commit).

## Baseline

- **M4 accepted** at `523f2e5c610fb9eef251af7c302af41a028786ab`, annotated
  tag `m4-accepted` (tag object `8a10c833e035…`), pushed and verified on
  2026-11-30. The tag is never moved. It is a historical milestone, not a
  software release.
- The M4 implementation freeze is lifted for approved release work (#214).
- The M4 record ([R5-MAINTAINER-RECORD](evidence/M4/R5-MAINTAINER-RECORD.md))
  and its revision binding are preserved unchanged.

## Versioning

| Identifier | Meaning |
|---|---|
| `m4-accepted` | Historical acceptance of M4. Not a release. |
| `v0.1.0-rc.1` | First release candidate. Not published until A1–A6 and A8 pass, including #216, and the maintainer accepts the candidate. |
| `v0.1.0-rc.N` | A changed candidate gets a new number; a published tag is never moved. |
| `v0.1.0` | First stable release: a Zork-capable MDL-Racket, not a declaration of complete MDL conformance. |

`info.rkt` currently says `0.1.1`, which predates this scheme; the
packaging stage sets the package version to match the candidate.

## Rules for every release PR

1. Acceptance criteria stated in the PR before implementation.
2. Historical semantics investigated (manual first, then pinned Confusion
   probes in a disposable game copy) where behaviour is touched.
3. Regression tests added before or with the change.
4. `make test` and the full local `make m4-check` (all four technical
   terms PASS: SCENARIO_PARITY, GAMEPLAY_RELIABILITY, PLAYABLE,
   FULL_COMPLETION). The hosted reference job reports GAMEPLAY_RELIABILITY
   NOT RUN, so it is not sufficient on its own.
5. `make m4-scenarios-per-prefix` for changes to runtime semantics,
   scenario execution, persistence or the game adapter.
6. An independent critical review for significant changes; blocking
   findings resolved before merge.
7. Hosted CI green; evidence recorded under
   `docs/evidence/releases/v0.1.0/dev/` (development) or
   `docs/evidence/releases/<candidate>/` (qualification).
8. No Zork-specific behaviour in general MDL primitives; no change to the
   original game logic; no weakening of strictness, confinement or the
   security model.

On every code-changing revision `make m4-accept` exits 3 with
M4_ACCEPTED NOT YET. A release qualification checks that the revision
binding is the **only** unmet M4 requirement; it is never made to pass by
editing the M4 record.

## Stages

Order of work as set by the maintainer (2026-11-30). Item numbers A1–A8
are the #214 checklist identifiers.

### Stage A — Reproducible installation and source acquisition (A1)

Initial clean-clone run on 2026-11-30, recorded in
[CLEAN-INSTALL-2026-11-30](evidence/releases/v0.1.0/dev/CLEAN-INSTALL-2026-11-30.md):
a fresh clone of `main` `b9655bf` with an empty Racket add-on directory
installs, fetches, plays, saves and restores. Findings to resolve:

| # | Finding | Work |
|---|---|---|
| A1.1 | `make sources` verifies the two commit pins but not the 13 game-file hashes; those are only checked by the game-save path (`zork/game-command.rkt`). **Resolved by #224** (`zork/sources.rkt`). | Verify the 13 hashes (plus the two pinned help/info files) at acquisition, from one machine-readable list that the Racket manifest is tested against. |
| A1.2 | Players need Python only to run `make sources`. **Resolved by the A1.2/A1.6 slice** (ADR-0069): `racket -l zork/sources -- fetch [--update]` clones only mdlzork with git, with the checks of `scripts/fetch_sources.py`, then verifies the 15 files; the README Quick start uses it. The launcher's missing-sources messages now name the fetch command (ADR-0071). Remaining: the destination is still the clone's `.cache` (A1.5). | A Racket-only source command for players (mdlzork only, git-based, same immutability checks); `make sources` stays the developer path (both pins). |
| A1.3 | The package name is taken from the clone directory (`raco pkg install --link` in `repo/` names the package `repo`). | Document `--name mdl-racket` or set it in the packaging stage. |
| A1.4 | `collection 'multi` makes `docs`, `scripts` and `tests` top-level collections and compiles them at install. | Restrict what a player install compiles (Stage F decides the layout). |
| A1.5 | The game directory is found only as `zork/../.cache/upstream/…`. | A documented source-root search (option, environment variable, the clone's `.cache`, a user data directory) so a non-linked install can play. |
| A1.6 | Offline and repeat installs are untested. **Partly resolved by the A1.2/A1.6 slice** for the player command: `tests/game_sources_fetch_test.rkt` (local fixture repositories, no network) shows a repeat `fetch` is a no-op that verifies without contacting the remote, and one-line messages with exit codes for no git (2), clone or fetch failure (1, git's message), missing commit (1, `--update` hint), modified checkout, wrong remote, not a repository and hash mismatch (1); a recorded run against GitHub is in [A1.2-FETCH-2026-11-30](evidence/releases/v0.1.0/dev/A1.2-FETCH-2026-11-30.md). Remaining: repeat `make sources` (Python path) is not tested as a no-op (it always runs `git checkout`); an offline machine with a copied cache works for `fetch` (the no-op path needs no network) but git bundles are not supported or tested. | Tests: repeat `make sources` is a no-op; an offline machine with a copied cache or git bundles verifies; clear messages for no network, no git, missing commit, modified checkout, hash mismatch. |
| A1.7 | Release artifacts must not contain the game sources or Confusion. Note from the #227 review: `zork/sources.rkt` now declares `default-mdlzork-checkout` with `define-runtime-path`, which names the whole mdlzork checkout; a distribution that embeds `zork/sources` (for example with `raco exe`/`raco distribute`) would collect it, so Stage F must exclude it or change that declaration. | A package-contents check in Stage F; `.cache/` is already untracked. |

Acceptance: a new user installs and plays from the documentation alone, on
each supported configuration, with every documented command exercised by a
test or a recorded run.

### Stage B — Modern Racket compatibility (A2)

- Fix or document #181 (empty custom-port writes on Racket CS), with tests
  that tell zero-byte data writes apart from explicit flushes. *Resolved by
  #223 (ADR-0068): the runtime never issues a zero-length write.*
- Add a CS job to hosted CI; keep 8.10 BC as the regression reference.
  *Done in #223 (`smoke-cs`, Racket 9.3 CS pinned by digest) and #230
  (`game-cs` in the reference workflow: `make test-historical` and `make
  m4-check` on the same image after asserting the Chez Scheme VM; first run
  23m56s, all four M4 terms PASS). Remaining: per-prefix scenario runs on
  CS (about 100 min; a scheduled or release-time job), a local CS run, and
  DrRacket on CS.*
- Support matrix, stated only with evidence. Proposed for v0.1.0, Linux
  x86_64: Racket 8.10 BC (CI), one pinned current CS release (CI and
  local), and 7.9 BC (local developer machine, reported but not required).
  macOS and Windows are unsupported until tested; the save-directory mode
  checks (0700) are POSIX-specific.
- The release qualification runs the M4 regression gate and the release
  smoke test on every required configuration.

### Stage C — CLI and DrRacket usability (A3, #218)

- One documented launch path each: `racket -l zork/cli -- [options]` and,
  in DrRacket, `(require zork)` then `(run-zork)`.
- Regression tests: startup, output flushing and newlines, the extra blank
  lines seen in DrRacket for scenery and the leaflet, Ctrl-C, EOF, normal
  quit, exit codes, launcher diagnostics.
- Findings already seen: the launcher notice says "RESTORE is unsupported",
  which is false with `--game-save-dir`; a missing or non-private
  `--game-save-dir` is reported as a strict failure (exit 1) after the game
  has booted, instead of as a usage error (exit 2) before it.
  Found while validating the README (2026-11-30): without
  `--game-save-dir`, `save` prints `Saving.` and writes nothing, and
  `restore` prints `Restored.` and then ends the session with a strict
  failure (exit 1), which a player cannot anticipate; a safe default (for
  example a per-user game save directory, or a clear message before play)
  is needed. At EOF the game prints `Beg pardon?` before the launcher
  reports exit 4. Launcher options must follow `--`
  (`racket -l zork/cli -- --help`).
- *Status of these findings (2026-11-30, ADR-0071,
  `tests/launcher_usability_test.rkt`).*
  - The "RESTORE is unsupported" notice was already accurate: with
    `--game-save-dir` the launcher prints the game-save notice instead
    (checked by hand on `main` c75c232). The plain notice now also says how
    to enable save and restore.
  - An unusable `--game-save-dir` (missing, not 0700, containing `..`, or
    inside `.cache/upstream`) is now a usage error (exit 2) before the
    notice and the game; `run-zork` raises `exn:fail:zork-launcher` before
    printing anything. The checks are the ones `game-command-play` still
    makes when it starts.
  - Without `--game-save-dir`, `restore` stays the strict ADR-0048 failure
    (exit 1), now followed by a launcher line saying how to enable saving.
    A safer default (for example a per-user save directory, or RESTORE
    returning FALSE in this mode) would change a maintainer decision and
    the no-file policy (ADR-0055), so it is left to the maintainer
    (asked on #214).
  - `Beg pardon?` at EOF is faithful: pinned Confusion prints it too
    (`tests/historical_interactive_test.rkt`); unchanged.
- Persistence across CLI and DrRacket sessions (save in one, restore in the
  other).
- #218, `#lang mdl` result printing. Design to validate against the manual
  and pinned Confusion: a `#lang mdl` module is evaluated like a loaded
  file, so it prints no top-level results; explicit MDL output keeps its
  semantics; historical FLOAD keeps its own; an interactive MDL listener,
  if one is built later, prints with MDL's own printer, never Racket's.
  The maintainer's uncommitted local edit to `mdl/lang/reader.rkt` is not
  touched; the implementation is written and reviewed separately. Tests
  that depended on Racket printing module results are rewritten to assert
  the same values explicitly, without losing any check.
- A full historical MDL listener is not required for the release.

### Stage D — Persistence robustness (A8, #216; release blocker)

- Native first: probe what pinned Confusion's SAVE does when it cannot
  write (permission denied, missing directory, full disk where
  reproducible), in a disposable game copy. Note: `77patch.mud`'s DO-SAVE
  ignores SAVE's result and always prints `Saving.`; the game has no
  failed-save path, so a host diagnostic must not alter the game's logic.
- Required behaviour after a recoverable host storage failure during the
  game's `save`: an unambiguous diagnostic, the session continues, the
  previous valid save is preserved, and nothing reports success.
- Failure injection tests: directory permissions, failed write, failed
  fsync, failed rename/replace, symlinked slot. Restore in a fresh process
  through both launch paths, including after a failed save.
- Internal invariant violations, unsafe runtime states and resource-limit
  exhaustion stay strict. Filesystem confinement and trust boundaries are
  unchanged.
- Game saves, host checkpoints and historical MDL SAVE/RESTORE stay
  separate; no general MDL continuation semantics through the Zork
  adapter (#204 is the conformance item).
- *Status (2026-11-30).* Native probe recorded
  ([216-NATIVE-SAVE-PROBE](evidence/releases/v0.1.0/dev/216-NATIVE-SAVE-PROBE.md)):
  Confusion always prints `Saving.`, returns `#FALSE ()` only when it cannot
  open the file, and overwrites a writable prior save in place. The
  behaviour above is implemented as ADR-0070 (`exn:fail:save-store`, SAVE
  returns `#FALSE ()`, launcher diagnostic, exit 1 at the end of a command
  line session), with injection and fresh-process tests in
  `tests/game_save_failure_test.rkt`. Merged in #226 (623391d) after the
  full local gate (smoke, test-historical, test-python, m4-check, per-prefix;
  all exit 0); #216 is closed.

### Stage E — User documentation and limits (A4, A6)

Installation, CLI, DrRacket, persistence, MDL examples, troubleshooting and
known limitations, stating: source provenance; reconstruction and patch
boundaries; supported environments; persistence compatibility guarantees
and limits; the local single-user security model (same-UID trust of the
save directory; checksums are integrity, not authentication); the
implemented MDL subset versus complete historical MDL. No shared,
networked or untrusted MDL execution is advertised while #120 is open.

### Stage F — Packaging and licensing (A5)

Reproducible package build; licence review of everything that can enter an
artifact (runtime MIT-0; Confusion GPLv3 and the game sources stay
external); package-contents check; install from the packaged artifact;
release smoke test through the public install and launch paths (install,
acquire sources, boot, short fixed route, save, restore in a fresh process,
quit, compared with a committed transcript); release notes and changelog.
*Status (2026-11-30):* the release smoke test exists as `make
release-smoke-install` and `make release-smoke-persistence`
(`scripts/release_smoke.sh`, transcripts in `tests/release-smoke/`). Its
first hosted run on the minimal `racket/racket` images found that the README
install failed there: the runtime requires `racket/mpair`
(`compatibility-lib`), which `info.rkt` did not declare, so `raco pkg
install --auto` did not install it (a full Racket distribution has it, which
hid the gap locally and in the `smoke-cs` job, which installs it by hand).
`info.rkt` now declares it. It
installs a clone of the committed HEAD as the README does, a linked install
of the clone; installing from a packaged artifact waits for the artifact
decision (packaging check, still pending).

### README

The README is restructured now (an early version with every command
validated) and finalized after Stages A–E. Milestone histories, PR
inventories and verification reports move to a history document under
`docs/`; no evidence is deleted.

## Release acceptance (A7)

Designed in ADR-0066. Summary:

- Evidence per candidate in `docs/evidence/releases/<version>/`: a
  machine-readable `release-manifest.json`, the technical verification
  report, a maintainer record template, the completed record when the
  maintainer accepts, known limitations and accepted deviations, artifact
  checksums and provenance.
- `make release-check` performs the automated technical qualification on
  the current configuration and writes a qualification report bound to the
  commit. `make release-accept` validates every required qualification
  report and a completed, revision-bound maintainer record. Both fail
  closed.
- The agent prepares templates, manifests and evidence; it never writes,
  completes or signs the maintainer's acceptance.
- Implemented (proposed, for review): `make release-check
  PLATFORM=<platform-id>` and `make release-accept` (`RELEASE_VERSION`
  defaults to `v0.1.0-rc.1`), in `scripts/release_check.py`; how to run
  them is in [TESTING](TESTING.md#release-214-a7-release-qualification-and-acceptance-2026-11-30).
  The proposed [v0.1.0-rc.1 manifest](evidence/releases/v0.1.0-rc.1/release-manifest.json)
  declares the platforms above. Installation, usability and persistence
  are real checks (`make release-smoke-install`, `make
  test-release-usability`, `make release-smoke-persistence`); packaging and
  licensing are still `pending-stage-F`, so no platform qualifies until they
  exist. No hosted job runs
  `make m4-accept` yet: a CI qualification needs full history and tags
  and a timeout for the per-prefix protocol.

## Not on the release path

#215 (extended gameplay fidelity) and #177 (general MDL conformance)
continue separately unless a finding blocks a release requirement. #120
blocks any shared or networked execution, not the local release.

## Escalation points

Maintainer acceptance of a candidate; repository permissions; an
unresolvable historical semantic ambiguity; a licensing or redistribution
decision; any change to the accepted M4 requirements or to the security
boundaries.
