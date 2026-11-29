# C3 SAVE image and isolated reconstruction

Date 2026-11-28. Local branch `feat/172-game-command-save`, based on
RESTORE decision commit `f3fcca80637c91c0e97f7d07e75f38ede70f7607`.

The recorder writes the game's SAVE call to a private host slot using the
approved option A boundary. Its profile differs from the C2 prompt image
profile. It captures ordinary terminal input, clock observations, RNG
verification data and transcript digest at DO-SAVE. The host independently
checks the pinned SHA-256 manifest before loading, verifies each FLOAD's
actual bytes, and checks the original source manifest when storing or
reading an image. Snapshot reads use LOOKUP on OBJECT-OBL and read the
existing object bindings.

The reconstruction probe validates the image and replays in a fresh session
with isolated input, output and clock. It checks every completed READSTRING,
clock observations, RNG and the SAVE boundary. It stops before the
following game output and demons. The live game's RESTORE does not yet
activate the candidate. This work does not provide the fresh OS process
continuation or any additional required gameplay branch credit.

The authoritative native evidence is C1 P2 at epoch 250776000 UTC. The
Racket image and its isolated reconstruction report MOVES=8 and LNTIN
CTICK=349. The native post-SAVE command prompt reports CTICK=348. The
recorded Racket transcript prefix ends before the game prints `Saving.`.
No seeds, inputs or game state were injected to make either run pass.

## Local tests and review

- `raco test tests/game_command_save_image_test.rkt` passed 14 assertions.
  It covers the real pinned game SAVE, exclusion of the startup SAVE,
  profile mismatch, altered source and upstream directory routing. An
  indirect symlink case initially failed until full path normalization.
- `raco test tests/game_command_reconstruction_test.rkt` first failed
  because the reconstruction entry point was absent. After implementation
  and mutations it passed seven assertions, including refusal of resealed
  MOVES, input and clock changes and an unchanged slot after reconstruction.
- `raco test tests/loader_test.rkt tests/game_command_save_image_test.rkt
  tests/game_command_reconstruction_test.rkt` exited 0 with 84 assertions.
  The loader test checks that editing a nested source file after verification
  cannot alter the snapshot the reader evaluates.
- Earlier in the package, `make test` exited 0 with 5,678 Racket assertions
  and 136 Python tests, one deselected. The historical target also exited 0
  with the 57 pinned observer and image assertions then in that target.
  Pinned tests now run under `make test-historical`, which fetches sources
  in CI. The smoke suite remains runnable with an empty source cache.
- `raco test tests/save_store_test.rkt` exited 0 with 24 assertions.
  A refused atomic rename preserved the previous slot and removed the
  temporary file.
- `M3_NATIVE=require MAKE=/tmp/c3-make /tmp/c3-make m3-check` exited 0
  with 7/7 passing stages, including fresh native parity. The wrapper
  checks the pins and clean checkouts without writing under upstream.

Independent Codex review found and prompted fixes for upstream path
routing, source identity and a potentially mutating FIND-OBJ snapshot read.
Final review found no blocker for the local package. The slot store assumes
the host controls its private directory and its parent. #120 remains a
blocker for exposed multi-session use.

Source pins and native executable SHA-256 are recorded in
[C3-P11-NATIVE.md](C3-P11-NATIVE.md). Both upstream trees remained clean.
The package introduces no access from MDL to the save directory, does not
copy any GPLv3 interpreter code, and needs the normal local pin verification.
No hosted CI exists for this branch. Game RESTORE, INV-06, and #172
remain open.
