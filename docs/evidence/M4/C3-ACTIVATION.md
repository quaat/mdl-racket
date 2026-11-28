# C3 game RESTORE activation

Date 2026-11-28. Local development follows SAVE image and reconstruction
commit `44eee1419de33ef6158de86d2b7c93ec9ab432c4`.

The activation probe starts the ordinary game and accepts game commands
through the parser. On RESTORE it validates and reconstructs an image
with isolated ports and clock observations. After it verifies the SAVE
boundary, a private host transfer discards the restoring game frames,
copies that session's actual RNG without drawing or reseeding, and enters
the candidate's existing REP loop. RDCOM prints the room and takes new
commands on the host terminal. The old process's output is retained and
the saved game is reusable. The host checkpoint's logical clock keeps its
existing contract.

The focused activation test first failed because the entry point was
absent. With the first implementation it printed the saved room and
stopped before consuming the live commands. The replay EOF check had
cached EOF on the shared port. Checking the replay input directly and
limiting each transfer input read to one byte corrected the issue.

Independent Codex review found a catch that returned FALSE for all
exceptions during restore and a missing time zone transfer. The handler
now treats save store access, image validation and replay mismatches
separately from internal loader and runtime failures. An injected source
read failure after startup verifies that internal failures propagate.
The review also examined opaque RNG ownership, transfer and flush, the
wall clock mode, the change to REP entry, and live port buffering. No
further blocking finding remained for a local prototype.

`make test` exited 0 with 5,684 Racket assertions and 136 Python
tests, one deselected. The historical target exited 0. Its
activation and fresh-process group passed 40 assertions, including
the exact game transcript for C1 P8, P1g (restoring process RNG),
P5a (downtime), P10a (repeat restore) and the new P12 zone case.
Racket reports exit 4 for those fixtures' intentional terminal EOF.
Native Confusion exits 0 with the recorded EOF diagnostic.
Native M3 exited 0 with all seven stages passing after the rerun used
the local Python dependency path. The first invocation lacked that
path and the three Python comparison and capture stages failed.

## Native P12

A starts and saves at 250776000 with TZ=UTC. B starts at 250779725 with
TZ=Europe/Oslo and enters `restore`, then `time`. Pinned Confusion prints
2 hours, 2 minutes, and 5 seconds. The result uses the saving game's
INTIME and the restoring process's wall time and timezone. Both transcript
repetitions and both diagnostic twins matched. All eight native processes
exited 0. The interpreter SHA-256 and upstream tree hash were unchanged.
Each pair ran in a fresh disposable game copy and naturally seeded
RANDOM at startup. The native copies and clock shim have been removed.

Reproduce with the pinned outputs of `make sources` and the reference
build available in the cache:

```sh
python3 -I docs/evidence/M4/c1_save_restore_probe.py \
  docs/evidence/M4/c3-p12-cases.json OUTPUT.json \
  --cache "$PWD/.cache" --shim-src "$PWD/scripts/reference/fixed_time.c"
```

See [case specification](c3-p12-cases.json) and
[native reference](c3-p12-reference.json).

## Scope

The activation entry point is currently exercised through the Racket test
launcher. The public Zork launcher still needs integration with the
game save store, and a later SAVE after a successful RESTORE needs a
history that reconstructs the previous activation boundaries. An image
recorded with the local time zone needs access to that zone when
verifying the original clock history. An image recorded in UTC can
replay its history and then switch to the restoring zone. These limits
do not affect C2 prompt checkpoints.

Both pinned source checkouts remained clean. The game and runtime retain
their original license and the adapter imports no GPLv3 Confusion code.
The store requires a private directory controlled by the local host.
#120 remains a blocker for exposed multi-session use. The official
M4 branch inventory and acceptance terms have not advanced.
