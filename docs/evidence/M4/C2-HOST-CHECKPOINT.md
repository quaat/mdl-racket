# M4 C2: host checkpoint slots and prompt-boundary resume

Date: 2026-11-27. Result: **technical checks PASS on an unmerged branch;
final independent review and GitHub publication BLOCKED.** This is ADR-0048
capability 2 / ADR-0061 Phase C2, not M4 acceptance. Base commit:
`98ed6c44899836602dea2e31a9de3d52bebf6c39` (`origin/main` available in
the supplied checkout). Branch: `feat/172-host-checkpoint` in the isolated
local clone `.claude/worktrees/c2-host-checkpoint/`. The branch commit SHA is
reported by `git rev-parse HEAD` after this record is committed.

Upstream pins (`sources.lock.json`): MIT zork
`d94501340842e006791fce0757dc0043b8ec8916`, mdlzork
`bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`. The mdlzork checkout was
clean before and after the final tests. Its current patched game-directory
whole-tree hash, from `find . -type f -print0 | sort -z | xargs -0 sha256sum |
sha256sum`, is `93ca29b596ae0a3456ab52bcdcba76442fabf4b0fb594b921e04fb1a2fb7fa6c`.
The handover lists `3041a19b…40c8`; the method or tree behind that value is
unclear. The pinned Git commit and checkpoint per-file source manifest checks
pass, so the native comparison uses those verified inputs. Pinned `mdli`
SHA-256 from `artifacts/m3/m3-check.json` is
`6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`.

## Implementation and limits

- `zork/save-store.rkt` maps confined 1–64-character ASCII slot names to a
  private mode-0700 host directory. It rejects a symbolic-link slot, limits
  reads and writes to the replay format's 4 MiB, writes a mode-0600 temp file
  in the directory, flushes and fsyncs it, renames it over the slot and
  fsyncs the directory. A pre-rename failure leaves the old slot intact; a
  post-rename directory-fsync error has uncertain durability. The canonical
  checkpoint's SHA-256 detects accidental corruption; it is not authentication.
- `zork/cli.rkt` adds `--save-dir DIR --save-slot SLOT [--save-after N]` and
  `--save-dir DIR --resume SLOT`. Both may be combined to save again after
  resume. N starts at zero and counts eligible RDCOM command prompts in this
  process. This scheduling consumes no MDL input. The CLI resolves and retains
  the checked physical directory, refuses `.cache/upstream`, and validates a
  resume image before creating a session. It reports save results on stderr.
  Restore suppresses historical output and prints a host prompt only after
  verification. Replay remains inside the existing no-write/no-network guard;
  only the bounded host store operation uses the launcher's guard.
- `mdl/replay.rkt` rejects a structurally impossible backward clock turn in
  preflight (`schema`). A structurally plausible but behaviorally inconsistent
  clock log still requires an isolated replay session to detect; it is never
  exposed as a live restored session. This is a limit of the handover's
  “before any session is created” requirement.
- No MDL construct, game source, puzzle rule, parser or RNG algorithm changed.
  Existing supported forms include the game's `READSTRING`, `RANDOM`, `SAVE`
  record and read-only allowlisted `OPEN`; in-game `RESTORE` remains a strict
  unsupported error (INV-06), as do arbitrary file writes and unknown forms.
  The host's resumed clock excludes downtime, unlike pinned native in-game
  RESTORE; the latter is a separate #172 decision. `run-zork` still writes no
  files. No web service, MDL evaluator endpoint or GPLv3 code was added.

## Tests and reference comparison

Toolchain: Racket v7.9 BC, `/usr/bin/python3` 3.9.2, `TMPDIR=/tmp`,
`PLTCOLLECTS=:$PWD`, `PYTHONPATH=.sandbox-pydeps/lib`. Every `make` below used
`PYTHON=/usr/bin/python3` in the isolated clone.

| Command | Exit | Evidence |
| --- | ---: | --- |
| `raco test tests/save_store_test.rkt` before implementation | 1 | missing module; regression written first |
| `raco test tests/persistence_cli_test.rkt` before CLI flags | 1 | unknown `--save-dir`; regression written first |
| `raco test tests/save_store_test.rkt` with shared-directory regression before fix | 1 | private-dir assertion failed; final: 22 checks PASS |
| `raco test tests/persistence_cli_test.rkt` with cycle regression before fix | 1 | `--save-slot` plus `--resume` rejected; final: 36 checks PASS |
| `make test` | 0 | 5,678 Racket checks; 136 Python passed, 1 deselected; `/tmp/m4-c2-final-test.log` |
| `make test-historical`, `test-m2-g3`, `m3-source-progress`, `test-m3-interactive`, `test-m3-session`, `test-m3-launcher`, `test-m3-bang` | 0 each | `/tmp/m4-c2-final-<target>.log` |
| `make m3-check` | 0 | all seven stages PASS, including fresh native capture parity; `artifacts/m3/m3-check.json` |
| `make m4-check` | 0 | 26 scenarios PASS, persistence PASS (CLI test then had 32 checks), M3 session/launcher subchecks PASS; `artifacts/m4-check/m4-check.json` and `/tmp/m4-c2-final-m4-check.log` |
| `raco test tests/persistence_cli_test.rkt` after the final `..` directory guard | 0 | 36 checks PASS, including rejection of a symlink/parent path; this focused rerun followed `m4-check` |
| `git diff --check` | 0 | no whitespace errors |

The existing persistence oracle is the pinned Confusion
[`troll-combat-reference.json`](troll-combat-reference.json), with commands in
`tests/scenarios/troll-combat.json`, fixed epoch 250776000 UTC and START seed
10438660480. `tests/persistence_replay_test.rkt` compares save-before-combat,
save-after-combat, pending lamp event, both RNG words, selected 34-field
state, transcript digest and continuation to the native transcript. The
explicit `<RANDOM 12345 67890>` reseed is exercised in
`tests/replay_checkpoint_test.rkt`. The CLI regression checks a save in one
process, a fresh-process resume and quit, repeated resume of unchanged bytes,
a later save/resume cycle, no duplicate boot output, and invalid image,
clock history, slot and directory rejection. The current 26-scenario M4 gate
continues to report the same five terms: SCENARIO_PARITY PASS;
GAMEPLAY_RELIABILITY NOT YET (20/23, all three `save.*` branches unfiled);
PLAYABLE NOT RUN; FULL_COMPLETION NOT RUN; M4_ACCEPTED NOT YET. The formal
`save.player-facing-resume` gameplay branch is deferred to C4; the aggregate
report's “not implemented” reason reflects that absent declared check, not
the availability of this C2 CLI interface.

## Review, incident and next action

An independent reviewer found a temp-path race in a shared writable save
directory, ambiguous save timing, delayed error feedback and missing later
save cycles. The first re-review found path-retargeting and a mode-0500 gap.
All findings were changed and covered by focused tests. That reviewer then
hit a session usage limit, so no final independent green review exists; this
record does not call self-review independent. A GitHub issue creation attempt
was rejected by automatic approval review (“MCP tool call requires approval,
but approval policy is never”); no issue, PR, hosted CI or final issue/PR
comment could be published. The local task record is `C2-TASK.md`.

During the red security test, before the upstream-directory guard was fixed,
the test wrote `forbidden.save` under the pinned game directory. It was
removed immediately, and the upstream Git checkout was verified clean before
native comparison and after the final gate. No tracked source changed.

**Recommended next action:** obtain a final independent security review of
this branch and publish its issue/PR when the GitHub approval policy permits.
Only then promote C2 branch evidence; C3 remains gated on the maintainer's
answer on #172. The M4 milestone remains NOT YET.
