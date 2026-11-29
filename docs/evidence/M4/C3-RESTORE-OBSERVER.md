# C3 slice: host decision at RESTORE

Date: 2026-11-28. Local branch `feat/172-game-command-save`, following the
SAVE observer package `4f2ec52f514848e191513fca39bbe487387fd50c`.
This slice provides the generic host decision boundary needed by the Zork
adapter. It does not create a save image or implement successful restoration.
The three `save.*` gameplay branches and INV-06 remain uncovered/open.

## Behaviour

RESTORE without an observer has its exact ADR-0048 strict error. An opted-in
context/session validates one STRING file-spec, then calls its host-only
observer with the compiled caller ATOM and a detached file-spec. The callback
may return Racket `#f` for a missing/invalid image; RESTORE then returns an
MDL FALSE and the current game continues. A successful adapter must raise a
private nonlocal transfer, caught outside the old session. Any other normal
callback return is a strict error. Callback exceptions and transfers are not
swallowed. No MDL code can install or invoke this callback, and no file I/O
was added to the generic runtime.

`tests/restore_call_observer_test.rkt` covers the default strict error,
validation before callback, detached STRING, false return, unexpected return,
direct nonlocal transfer and a transfer from the actual patched DO-RESTORE
through the interactive host loop. For native C1 P6b's missing-image path,
it enters `save`, `restore`, `score` through the unchanged game parser under
the fixed epoch 250776000 UTC. It sees `Saving.`, `Restored.`, then a 0/500
score in 3 moves. The test uses the host callback to report no image, as
native P6b ran without `SAVEFILE/`; it does not claim a durable image exists.

## Evidence

Failing-before: `raco test tests/restore_call_observer_test.rkt` exited **1**
after the first strict-default assertion, because `make-mdl-context` did not
accept `#:restore-observer`. After implementation, the focused test exits
**0**, 20 checks passed. It is included in `scripts/test_racket.sh`.

| Command | Exit/result |
|---|---|
| `make test` | 0; 5,721 Racket checks, 136 Python passed, 1 deselected |
| `raco test tests/restore_call_observer_test.rkt` | 0; 20 checks passed |
| `/tmp/c3-make test-historical` | 0; historical probes and 39 Racket checks passed |
| `M3_NATIVE=require MAKE=/tmp/c3-make /tmp/c3-make m3-check` | 0; 7/7, including fresh native parity |
| `m4-check` on this slice | NOT RUN; the preceding SAVE-observer code commit `1659c73` passed, but that result is not attributed to this RESTORE change |

`/tmp/c3-make` verifies the two pinned upstream checkouts by commit, clean
status and remote URL, then uses a read-only source prerequisite. The pins
are MIT Zork `d94501340842e006791fce0757dc0043b8ec8916` and
Confusion/game `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`. The native
executable SHA-256 remains
`6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`.
No upstream file or golden reference was changed. This slice adds no server,
game file access or GPLv3 code copy.

An independent Codex review found no blocker. It independently ran the
focused test and diff check. The reviewer suggested full interactive transfer
coverage, which was added and re-reviewed. Remaining nonblocking detail:
the test checks that `Restored.` is present but not exact transcript ordering
or absence of later text; successful adapter goldens must assert those.
The next task is a bounded, versioned SAVE-time replay image in `zork/`,
validated isolated reconstruction, restoration of the current process RNG
and wall-clock mode, then native P2–P11 and fresh-OS-process comparisons.
