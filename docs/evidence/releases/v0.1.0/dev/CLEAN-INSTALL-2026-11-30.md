# Clean-clone installation run — 2026-11-30

Stage A reconnaissance for #214 (A1). Result: **the documented developer
path works from a clean clone; seven findings listed in
[RELEASE-PLAN](../../../../RELEASE-PLAN.md), Stage A.** This is not the
A1 gate; it is the starting point for it.

## Environment

- Linux x86_64 (Debian, kernel 5.10), Racket 7.9 BC (full distribution, so
  `rackunit-lib` was already present), Python 3.9.2 (`/usr/bin/python3`),
  git; network limited to `github.com` and `codeload.github.com`.
- Clean clone of `https://github.com/quaat/mdl-racket.git` at
  `b9655bf` (main after #220) into a fresh temporary directory.
- An empty Racket add-on directory (`PLTADDONDIR=<tmp>/addon`, no
  `PLTCOLLECTS`), so no previously installed or linked project package was
  visible.

## Commands and results

| Step | Command | Exit | Notes |
|---|---|---|---|
| Install package | `raco pkg install --auto --link` | 0 | 11 s. Package registered as `repo` (the clone directory's name). `docs/evidence/**`, `scripts/**` and `tests/**` were compiled as collections. |
| Fetch sources | `make sources` | 0 | 2.5 s. "Verified 2 source repositories". Commits verified; the 13 game-file hashes were not checked at this step. |
| Play | `racket -l zork/cli -- < input` with `look`, `open mailbox`, `read leaflet`, `quit`, `y` | 0 | 5.9 s. Launcher notice, the twelve "loaded" lines, the opening room, the leaflet text, the score line. |
| Save | `racket -l zork/cli -- --no-notice --game-save-dir D` with `open mailbox`, `take leaflet`, `north`, `save`, `quit`, `y` (D created with `mkdir -m 700`) | 0 | `Saving.`; `D/zork-game.save` written, mode 0600, 3,052 bytes. |
| Restore (fresh process) | same options, input `restore`, `look`, `inventory`, `quit`, `y` | 0 | `Restored.`, the north side of the house, "You are carrying: A leaflet". |
| No sources | `.cache` moved away, then `racket -l zork/cli -- --no-notice` | 2 | "the pinned game directory is missing: …" and "Run `make sources` in the repository root first." |
| No package | an empty add-on directory, `racket -l zork/cli --` | 1 | Racket's `collection not found … "zork"`; no project-specific hint. |
| Non-private save dir | `--game-save-dir` on a mode-0755 directory | 1 | Notice printed, then `zork: strict failure: game-command-record-run: save directory must be private (mode 0700)`. |
| Missing save dir | `--game-save-dir` on a nonexistent path | 1 | `zork: strict failure: … save directory does not exist: …` |

## Findings (also in the plan)

1. `make sources` checks commits only; the 13 file hashes are checked only
   by the game-save path.
2. A player needs Python only to fetch sources.
3. The package name follows the clone directory.
4. `collection 'multi` makes `docs`, `scripts`, `tests` collections.
5. The game directory is located only relative to the clone.
6. Offline and repeat acquisition are untested.
7. The launcher notice says "RESTORE is unsupported", which is false with
   `--game-save-dir`; save-directory problems with `--game-save-dir` are
   strict failures (exit 1) after boot rather than usage errors (exit 2),
   unlike the same checks for `--save-dir`.

Not yet checked: a minimal Racket distribution (where `--auto` must
download `rackunit-lib`), Racket CS, other operating systems, a package
installed from an archive rather than linked.
