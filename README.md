# M4 acceptance evidence archive (2026-11-29)

Generated artifacts of the M4 technical verification of the MDL-on-Racket
Zork harness. Kept on the orphan branch `evidence/m4-acceptance`, outside
the source history. Nothing here is the maintainer's R5 record.

## Contents

| Directory | What it is |
|---|---|
| `accept-run-e29675f/` | The final technical verification. Tested commit `e29675f2fad00528293f0be8a5adfeb93aa98f28` (tree `ff716cf0b781b6b2406ab268affe222411ea495e`), merged as `main` `e09c519a4c4978e9e71f0179f1606e3d744e87ec` (same tree). |
| `gates-main-47d4c0e/` | The gates on `main` `47d4c0ec54dc685c289aa17c04c6c3d53b2c2e31` before the thief bag-drop change. `make m4-accept` was started there and stopped on purpose; no acceptance result exists for that commit. |
| `accept-run-71502b3-authoring-session/` | The authoring (Codex) session's `make m4-accept` on its candidate `71502b3` (exit 3: INV-06 then listed open, and R5), with its handoff notes and console logs. Inherited evidence. |
| `sources.lock.json` | The source pins at the tested commit. |

In `accept-run-e29675f/`:

- `run.sh`: the exact script that ran the commands, in order.
- `status`: each command's exit status and duration. `m4-accept exit 2` is GNU Make's status for a recipe that returned 3; the report's own `exit_code` is 3.
- `provenance.txt`, `provenance-after.txt`: commit, tracked-tree cleanliness before and after, Racket, Python and Make versions, the `mdli` SHA-256, the source lock.
- `*.log`: full output of each command.
- `m4-check-artifacts/`: the `make m4-check` report (`m4-check.json`) and per-target logs.
- `m4-accept-artifacts/`: the `make m4-accept` report (`m4-check.json`) and per-target logs, including `logs/m4-scenarios-per-prefix.log` (26 scenarios, 947 boots).

## Result of the final run

`make m4-accept` exit 3. 37 of 37 declared checks PASS. SCENARIO_PARITY,
GAMEPLAY_RELIABILITY (36 of 36 branches, baseline v3), PLAYABLE and
FULL_COMPLETION PASS. M4_ACCEPTED NOT YET with one reason: R5, no maintainer
record. Manual corpus: 74 PASS, 14 XFAIL, 0 FAIL, 0 XPASS.

## Execution configuration

- Racket 7.9 BC, Python 3.12.2, GNU Make 4.3, Linux x86-64; one job at a time.
- Pins: MIT Zork `d94501340842e006791fce0757dc0043b8ec8916`; mdlzork (December 1977 reconstruction and Confusion) `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`; pinned `mdli` SHA-256 `6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789` (this SHA depends on the build's date and time; the interpreter's identity is the pinned commit and build flags); manual transcription `taradinoc/mdl-docs` `89707367b951ea79bedc71f51ab213886e0f62ce`.
- Environment: `PLTCOLLECTS=":<checkout>"`, `TMPDIR=/tmp`, `M4_TARGET_TIMEOUT=14400`, `M3_NATIVE=require` for `m3-check`. Boot clock 250776000 UTC.
- Paths in the logs are those of the machine that ran them.

## Reproduce

```sh
git clone https://github.com/quaat/mdl-racket.git && cd mdl-racket
git checkout e29675f2fad00528293f0be8a5adfeb93aa98f28
raco pkg install --auto --link        # or: export PLTCOLLECTS=":$PWD"
python3.12 -m pip install -r requirements.txt
make sources                          # fetches and verifies both pins
make reference-build                  # builds the pinned Confusion interpreter
make test && make test-historical
make test-conformance-harness && make test-manual
M3_NATIVE=require make m3-check
M4_TARGET_TIMEOUT=14400 make m4-check
M4_TARGET_TIMEOUT=14400 make m4-accept   # about 2.2 hours; exit 3 expected without an R5 record
```

Compare `artifacts/m4-accept/m4-check.json` with
`accept-run-e29675f/m4-accept-artifacts/m4-check.json`: the checks, their
statuses and the terms should agree; timings, timestamps and host paths
will differ.

## Integrity

`SHA256SUMS` (next to the archive on the branch) lists the SHA-256 of the
archive file and of every file inside it.
