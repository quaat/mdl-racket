# User guide: playing the 1977 Zork on MDL-Racket

This guide is for players and for people running MDL programs on this
runtime. It goes deeper than the [README](../README.md) on installation,
the command line, DrRacket, saved games, compatibility, the security model
and troubleshooting. The README remains the short introduction; this guide
does not repeat its examples.

Everything shown here was run on Linux x86_64 with Racket 7.9 BC on
2026-11-30 (`main` at `1985811`, mdlzork pin `bdcd4a671b47`). Output is
quoted as observed; long output is shortened with `…`. Where something
comes from the code or a decision record and was not run for this guide,
the text says so.

## Contents

- [Installation](#installation)
- [Getting the game sources](#getting-the-game-sources)
- [Playing on the command line](#playing-on-the-command-line)
- [Playing in DrRacket](#playing-in-drracket)
- [Saving and restoring](#saving-and-restoring)
- [Compatibility of saved games](#compatibility-of-saved-games)
- [Security model](#security-model)
- [Troubleshooting](#troubleshooting)
- [Running MDL programs](#running-mdl-programs)
- [Known limitations](#known-limitations)

## Installation

**Player path.** You need Racket and `git`. Follow the README
[Quick start](../README.md#quick-start): clone the repository, register the
clone as a package with `raco pkg install --auto --link --name mdl-racket`,
fetch the game sources, and run `racket -l zork/cli`. Registering the
package is what makes `racket -l zork/...` find the code from any
directory. Instead of installing it, you can point Racket at the clone for
one shell:

```bash
cd mdl-racket
export PLTCOLLECTS=":$PWD"     # the leading ":" keeps Racket's own collections
racket -l zork/cli -- --help
```

**Racket versions.** Tested: 7.9 BC, 8.10 BC and 9.3 CS (see the README
[supported environments](../README.md#supported-environments)). The package
declares no minimum version; older versions are not tested. macOS and
Windows are not tested.

**Developer path.** Developers also need `make` and Python 3.9 or later
and use `make sources`, `make test` and the reference tools. See the README
[development section](../README.md#development-and-contribution) and
[TESTING](TESTING.md); `make doctor` reports the toolchain.

## Getting the game sources

The game files are not part of this repository. They are fetched from the
mdlzork reconstruction at the commit pinned in `sources.lock.json` and
checked file by file against pinned SHA-256 hashes (13 game files and the
two help files). See [PROVENANCE](PROVENANCE.md) for what these files are.

### Fetch

```text
$ racket -l zork/sources -- fetch
Cloning mdlzork from https://github.com/heasm66/mdlzork.git into …/.cache/upstream/mdlzork ...
Verified 15 pinned game files (mdlzork bdcd4a671b47) in …/.cache/upstream/mdlzork/mdlzork_771212/patched_confusion
```

Exit status 0. The checkout goes to `.cache/upstream/mdlzork` in the clone.
Run again, `fetch` does not contact the network and writes nothing:

```text
$ racket -l zork/sources -- fetch
mdlzork checkout already at the pinned commit bdcd4a671b47; nothing fetched
Verified 15 pinned game files (mdlzork bdcd4a671b47) in …
```

`fetch` never overwrites local changes. It needs `git` on `PATH` and only
the https URL from the lock file; it never asks for credentials.

### Update

If an existing checkout lacks the pinned commit (for example after the pin
changed), `fetch --update` fetches it from the remote, then checks it out:

```text
$ racket -l zork/sources -- fetch --update
Fetching bdcd4a671b47 from https://github.com/heasm66/mdlzork.git ...
mdlzork checkout already at the pinned commit bdcd4a671b47; nothing fetched
Verified 15 pinned game files (mdlzork bdcd4a671b47) in …
```

### Offline, or from a copied checkout

A copy of a verified checkout (for example `cp -a` of
`.cache/upstream/mdlzork` from another clone) is accepted as it is: `fetch`
finds it clean at the pinned commit, prints `nothing fetched` and verifies
it, without network access. This was run with network access blocked.
`fetch --update` and a first clone do need the network.

### Verify only

`racket -l zork/sources` (no `fetch`) only verifies; it never writes or
fetches:

```text
$ racket -l zork/sources
Verified 15 pinned game files (mdlzork bdcd4a671b47) in …/patched_confusion
```

`--source-root DIR` verifies another directory.

### Exit codes and messages

Exit status: **0** verified; **1** an acquisition or verification problem;
**2** a usage error or `git` not found. Each problem is one line on stderr,
prefixed `fetch-sources:` or `verify-sources:`.

| Message (shortened) | Exit | Meaning and fix |
|---|---|---|
| `fetch-sources: git was not found on PATH; install git to fetch the pinned game sources` | 2 | Install `git`, or put it on `PATH`. |
| `fetch-sources: unknown switch: --bogus` | 2 | Wrong option; see `racket -l zork/sources -- fetch --help`. |
| `fetch-sources: cannot clone https://github.com/heasm66/mdlzork.git into … (check the network connection and the URL): fatal: unable to access …` | 1 | No network or a proxy refused the connection. Retry when online, or copy a verified checkout. |
| `fetch-sources: cannot fetch bdcd4a671b47 from … (check the network connection and the URL): …` | 1 | Same, for `--update`. |
| `fetch-sources: … exists but is not a git repository; move it aside and fetch again` | 1 | `.cache/upstream/mdlzork` is not a checkout. Move it away and fetch. |
| `fetch-sources: refusing to touch the locally modified checkout … (1 changed path); restore it with git, or remove it and fetch again` | 1 | A file in the checkout was changed or added. Undo the change, or delete the checkout and fetch again. |
| `verify-sources: 77np.mud: hash mismatch (expected …, found …)` followed by a summary and a hint | 1 | A game file differs from the pinned one. Same fix. |
| `verify-sources: the pinned game directory is missing: …` | 1 | Not fetched yet: run `fetch`. |

From the code, not run for this guide: `remote URL mismatch in …: origin is
…, sources.lock.json pins …; refusing to use it`; `missing pinned commit …;
run again with --update to fetch it`; `… has no checked-out files: an
earlier fetch was interrupted; remove … and fetch again` (all exit 1).

## Playing on the command line

```bash
racket -l zork/cli
racket -l zork/cli -- [options]        # options go after `--`
```

Developers can use `make play`, which runs `make sources` first.

### Options

`racket -l zork/cli -- --help` prints (exit 0):

```text
zork [ <option> ... ]
 where <option> is one of
  --fixed-clock <epoch> : Use a fixed session clock at EPOCH seconds (UTC) for reproducible runs
  --no-notice : Do not print the launcher preview notice
  --save-dir <dir> : Host-owned directory containing save slots
  --game-save-dir <dir> : Enable game SAVE and RESTORE using this private directory
  --save-slot <slot> : Write SLOT at RDCOM prompt number N (default 0)
  --save-after <n> : Save at eligible RDCOM command prompt N (default 0)
  --resume <slot> : Resume SLOT in a fresh process
  --help, -h : Show this help
  …
```

| Option | Use |
|---|---|
| `--game-save-dir DIR` | Enables the game's own `save` and `restore` (see [Saving and restoring](#saving-and-restoring)). Recommended. |
| `--fixed-clock EPOCH` | Fixed clock at EPOCH seconds, time zone UTC, for reproducible transcripts. Without it the real clock and your local time zone are used. |
| `--no-notice` | Omit the `[launcher]` lines printed before the game. |
| `--save-dir`, `--save-slot`, `--save-after`, `--resume` | Host checkpoints for testing ([below](#host-checkpoints)). Cannot be combined with `--game-save-dir`. |

The options must follow `--`. Without it, Racket reads them itself:
`racket -l zork/cli --help` prints Racket's own help and exits 0 without
starting the game, and `racket -l zork/cli --no-notice` fails with
`racket: bad switch: --no-notice` (exit 1).

### The notice

Before the game, the launcher prints lines marked `[launcher]`. They are
not game output. Without `--game-save-dir`:

```text
[launcher] Preview: this is the unchanged December 1977 Zork source running on
[launcher] an MDL-on-Racket runtime (not the original PDP-10 MDL). SAVE only makes
[launcher] an in-session record and RESTORE is unsupported; the game never writes
[launcher] files. To save and restore, start with --game-save-dir DIR (or call
[launcher] run-zork with #:game-save-dir), a private directory (mode 0700).
[launcher] A construct the runtime does not support stops the game with an
[launcher] error instead of being guessed at. Type `quit` to leave.
[launcher] ----------------------------------------------------------------------
```

With `--game-save-dir`:

```text
[launcher] Preview of December 1977 Zork on the MDL-on-Racket runtime.
[launcher] Game save images are enabled. Type `save` to keep your game.
[launcher] Start the launcher with this directory again and type `restore`.
[launcher] Type `quit` to leave. Unsupported constructs stop the session.
[launcher] ----------------------------------------------------------------------
```

Then the game's own load chain prints twelve `… loaded` lines, followed by
`Welcome to Dungeon.` (the 1977 game calls itself Dungeon).

### Exit codes

| Exit | Meaning | Observed for this guide |
|---|---|---|
| 0 | the game quit normally (`quit`, then `y`) | yes |
| 1 | strict failure (an unsupported construct or a host error), or a game `save` failed during the session; message on stderr. A failed save takes precedence over 0, 3 and 4. | yes (restore without a save directory; failed save) |
| 2 | usage error, including an unusable `--game-save-dir`, or the pinned game sources are missing | yes |
| 3 | the game quit after an MDL error (`zork: the game quit after MDL error(s): …` on stderr) | no, from the code |
| 4 | input ended (EOF) before the game quit | yes |
| 130 | interrupted (Ctrl-C) | yes (SIGINT) |

### End of input and Ctrl-C

End of input (Ctrl-D in a terminal, or the end of a piped file) ends the
session with exit status 4. The game answers the empty end-of-input line
with its own `Beg pardon?` before the launcher stops:

```text
There is a small mailbox here.
>Beg pardon?
>
zork: input ended (EOF) before the game quit
```

`Beg pardon?` is faithful: pinned Confusion prints it too (ADR-0071). The
last line is on stderr.

Ctrl-C (SIGINT) stops the game at once, prints `zork: interrupted` on
stderr and exits 130. Nothing is saved.

## Playing in DrRacket

With the package installed (or the clone on the collection path), in the
interactions window:

```racket
(require zork)
(run-zork #:game-save-dir "/home/you/zork-saves")   ; or (run-zork)
```

Type commands into the input box. `run-zork` starts a fresh game on each
call and never exits DrRacket.

Keyword arguments of `run-zork` (from `zork/main.rkt`):

| Keyword | Default | Meaning |
|---|---|---|
| `#:game-save-dir` | `#f` | Save directory for `save`/`restore`, same rules as `--game-save-dir`. |
| `#:clock` | the real clock | A clock from `mdl/loader`, for example `(make-fixed-mdl-clock 250776000)`. |
| `#:time-zone` | `'local` | `'local` or `'utc`. The command line uses `'utc` with `--fixed-clock`. |
| `#:notice?` | `#t` | Print the `[launcher]` notice. |
| `#:input`, `#:output` | current ports | Ports for the game. |
| `#:source-root` | the fetched game directory | Another copy of the pinned game directory. |
| `#:on-save-failure` | ignore | Called with the exception when a `save` could not be stored. |
| `#:verify-pinned-files?` | `#t` | Check the 13 game files against their pinned hashes before starting. `#f` is for test fixtures that are not the game. |

**Results.** `run-zork` returns a `zork-result` structure. Observed:

```text
#(struct:zork-result quit () #f)                    the game quit
#(struct:zork-result input-exhausted () READSTRING: input exhausted: …)   input ended
```

After an MDL error the kind is `quit-after-mdl-error` with the messages (not
observed here). Setup problems raise `exn:fail:zork-launcher` before
anything is printed, for example
`zork launcher: game save directory does not exist: /nonexistent-dir`; a
missing game directory raises its subtype
`exn:fail:zork-launcher:missing-source` with the hint
``Run `racket -l zork/sources -- fetch` (or `make sources`) in the repository root first.``
Strict runtime failures raise `exn:fail`. A failed `save` is reported on
the error port and through `#:on-save-failure`, not in the result.

**Stop.** DrRacket's Stop button interrupts a running game (the break
propagates out of `run-zork`) and leaves DrRacket usable. This and
`(run-zork)` with the defaults were checked by hand on Racket 7.9 BC in
2026-11 ([record](evidence/M4/DRRACKET-MANUAL-CHECK.md)); the `run-zork`
calls above were run from `racket -e` for this guide, not in DrRacket.
Saving and restoring in DrRacket has not been tried by hand.

## Saving and restoring

### The game's own `save` and `restore`

Create a private directory once, and always start with it:

```bash
mkdir -m 700 ~/zork-saves
racket -l zork/cli -- --game-save-dir ~/zork-saves
```

Type `save` in the game; in a later session, start with the same directory
and type `restore`. The README shows a full
[example](../README.md#save-and-restore).

**Directory rules.** The launcher checks the directory before printing the
notice or starting the game. A problem is a usage error, exit 2, and
nothing is created:

| Rule | Message when broken |
|---|---|
| not empty | `zork: game save directory must be a non-empty path` |
| no `..` in the path | `zork: game save directory may not contain ..` |
| it exists | `zork: game save directory does not exist: DIR` |
| outside `.cache/upstream` and the game directory | `zork: game save directory must be outside .cache/upstream` |
| mode exactly `0700` (owner only) | `zork: game save directory must be private (mode 0700)` |

The rules are checked in this order, and again at every `save`. From the
code: symbolic links in the path are resolved, and the checks apply to the
real directory. The launcher never
creates the directory for you. A directory outside the clone is
recommended.

**The save file.** There is one slot, as in 1977: `zork-game.save` in the
directory, mode `0600`. Each `save` replaces it (written to a temporary
file, synced, then renamed over the old one). The file is about 3 KB for a
short game; it holds the session's inputs and clock readings plus
verification data, and `restore` replays them (ADR-0061).

**What `restore` does.** The game resumes at the state of the `save`
command. The restoring process supplies the random numbers, and the real
time between the two sessions counts, as under pinned Confusion.

**If there is no save yet,** `restore` prints the game's `Restored.` and
nothing changes; this is silent, as in the original.

**If a save cannot be restored,** the game still prints `Restored.`, but
the launcher adds one line on stderr, the current game goes on unchanged,
and the exit status is not affected. Observed:

```text
zork: the saved game was not restored: replay restore (checksum): checksum mismatch: the checkpoint was modified or corrupted
zork: the saved game was not restored: game-image-reconstruct: SAVE-time verification differs from the image
```

The first is a damaged or edited file; the second is a save that this
runtime does not reproduce, for example one from another time zone (see
[compatibility](#compatibility-of-saved-games)).

**If a save cannot be stored** (the directory was removed or its mode
changed, the disk is full, a write fails), the game still prints its own
`Saving.`, but the launcher says on stderr that nothing was saved. Play
goes on, and your earlier save is untouched (ADR-0070). Observed, after
`chmod 755` on the directory during the game:

```text
zork: the game was NOT saved: SAVE: save directory must be private (mode 0700)
zork: ignore the game's "Saving." message; your earlier save, if any, was not replaced. You can keep playing and try `save` again.
```

Fix the problem and type `save` again. At the end of the session the
command line repeats the count and exits with status **1**, even if the
game quit normally and even if a later save succeeded:

```text
zork: 1 game save failed during this session; see the messages above.
```

In the rare case that the new file was written but could not be confirmed
on disk, the message is instead `zork: your game was saved, but the save
could not be confirmed on disk: …`, with the warning that after a system
crash `restore` may bring back the previous save (from the code; not
reproduced here). A save directory that now resolves into
`.cache/upstream` ends the session with a strict failure.

**Without `--game-save-dir`,** `save` prints `Saving.` and writes nothing,
and `restore` prints `Restored.` and then ends the session (exit 1):

```text
zork: strict failure: RESTORE: restoring a saved image is not supported (maintainer decision 2026-11-23; ADR-0048)
zork: to save and restore games, start the launcher with --game-save-dir DIR (a private directory, mode 0700).
```

**Time zones.** A game saved without `--fixed-clock` records "local time"
and is verified against the local time zone of the restoring process.
Restoring it under another time zone fails with `SAVE-time verification
differs from the image` (observed: saved with `TZ=UTC`, restore refused
with `TZ=America/New_York`, accepted with `TZ=UTC`). Start the restoring
session with the same `TZ`. A game saved with `--fixed-clock` uses UTC and
was restored under `TZ=America/New_York`, both with and without
`--fixed-clock`.

**Limits.** A session ends with a strict failure (exit 1) at its built-in
limits: 100,000 inputs, a 16 MiB transcript, a 4 MiB save image, 256
restore-then-save generations, or 1,000,000 random-number draws in a save's
history (ADR-0070; not reached for this guide). Because `restore` replays
the whole history, it takes longer the longer the game.

### Host checkpoints

Host checkpoints are a separate launcher feature for testing and
reproducible runs, not the game's `save`. The launcher records the inputs
and writes a slot at a chosen command prompt; `--resume` replays it in a new
process.

```text
$ mkdir -m 700 cp
$ racket -l zork/cli -- --fixed-clock 250776000 --save-dir cp --save-slot house --save-after 3
…                      (stderr: zork: saved slot house at command prompt 3)
$ racket -l zork/cli -- --fixed-clock 250776000 --save-dir cp --resume house
```

The slot file is `cp/house.save`, mode `0600`. Slot names are 1 to 64
letters, digits, `_` or `-`, starting with a letter or digit. Errors:
`zork: --save-dir requires --save-slot or --resume`, `zork: --save-slot and
--resume require --save-dir` and an invalid slot name (exit 2); a missing
slot is `zork: strict failure: load-slot: save slot does not exist: NAME`
(exit 1). In this mode the game's own `restore` is unsupported.

Neither feature is historical MDL `SAVE`/`RESTORE` of a whole interpreter
image (#204).

## Compatibility of saved games

The guarantee, decided for M4 (ADR-0061, "same game sources, any
runtime"):

- A saved game is accepted by **any version of this runtime** whose pinned
  game sources are the same: the hash of the 13-file game manifest in the
  save must match the files in use. The runtime commit and Racket version
  in the file are kept for diagnosis only.
- Acceptance is **gated by replay verification**: when restoring, the
  runtime replays the recorded inputs and compares the random-number state,
  the move count, a digest of the game state and a digest of the
  transcript at the `save`. If any differ, the save is refused with
  `SAVE-time verification differs from the image` and the current game
  goes on. A runtime change that alters game behaviour therefore shows up
  as a refusal, never as a silently different game.
- There is **no promise across different game sources.** If the game files
  differ from the pinned ones, the launcher does not start the game at all
  (see [Troubleshooting](#troubleshooting)). A future change of the pin may
  make older saves unusable.
- **Time zone:** see above. A save made without `--fixed-clock` restores
  only under the same local time zone.
- Not tested: moving a save between machines, between Racket BC and CS, or
  between runtime versions. The design allows it; refusal is the expected
  failure mode.

Host checkpoints follow the same rule (ADR-0061). Game saves and host
checkpoints are different formats and are not interchangeable.

## Security model

This is a **local, single-user** program.

- **Do not run it as a service.** Never expose the runtime as a shared,
  networked or multi-user MDL execution service, and never let untrusted
  people submit MDL code to it. A hostile MDL program can exhaust the
  host's memory ([#120](https://github.com/quaat/mdl-racket/issues/120)).
  The launcher itself offers no network service and no MDL listener.
- **The game cannot write files.** MDL code never receives a host path or
  a write capability. `OPEN` is read-only against an allowlist (the two
  help files, hash-checked); any other `OPEN` fails as if the file were
  absent or not writable (ADR-0055). While the game runs, a security guard
  refuses any file write, delete or network access; only the launcher's
  host code writes the save file when the game calls `SAVE`.
- **The save directory is trusted to its owner.** Anyone who can act as
  your user (same UID) can read, replace or edit your save files. The 0700
  and 0600 modes keep other users out; they do not protect you from
  programs running as you.
- **Checksums detect corruption, not tampering.** A save file carries a
  checksum and is replay-verified, so accidental damage is refused. Anyone
  who can edit the file can also recompute the checksum. Only restore save
  files you made.
- **The launcher checks the game files.** Before it prints anything, the
  launcher (command line in every mode, including host checkpoints, and
  `run-zork`, with or without a save directory)
  compares the 13 game files with their pinned SHA-256 hashes and refuses
  to start if one differs (exit 1). `racket -l zork/sources` lists every
  difference, including the two help files.
- **POSIX only.** The mode checks (0700 directory, 0600 file) assume POSIX
  permissions. Behaviour on Windows is not tested.

## Troubleshooting

All messages below were observed for this guide, unless marked.

| Symptom | Exact message (stderr) | Cause | Fix |
|---|---|---|---|
| Game does not start, exit 2 | `zork launcher: the pinned game directory is missing: …/.cache/upstream/mdlzork/mdlzork_771212/patched_confusion` and ``Run `racket -l zork/sources -- fetch` (or `make sources`) in the repository root first.`` | Sources not fetched | `racket -l zork/sources -- fetch` |
| Same, with `--game-save-dir`, exit 2 | ``zork: pinned game sources are missing; run `racket -l zork/sources -- fetch` (or `make sources`)`` | Sources not fetched (checked before the save directory) | Same |
| `racket -l zork/...` not found | `standard-module-name-resolver: collection not found … collection: "zork"` | Package not installed, and the clone not on the collection path | `raco pkg install --auto --link --name mdl-racket` in the clone, or `export PLTCOLLECTS=":$PWD"` there |
| Exit 2 at start | `zork: game save directory does not exist: DIR` | Directory missing | `mkdir -m 700 DIR` |
| Exit 2 at start | `zork: game save directory must be private (mode 0700)` | Mode is e.g. 0755 | `chmod 700 DIR` |
| Exit 2 at start | `zork: game save directory may not contain ..` | Path has a `..` segment | Give the path without `..` |
| Exit 2 at start | `zork: game save directory must be outside .cache/upstream` | Directory inside the fetched sources | Use a directory outside the clone |
| Exit 2 at start | `zork: --game-save-dir is separate from host checkpoint options` | Mixed `--game-save-dir` with `--save-dir` etc. | Use one or the other |
| Exit 2 at start | `zork: --fixed-clock expects integer seconds, got "abc"` | Not an integer | e.g. `--fixed-clock 250776000` |
| Exit 2 at start | `zork: unknown switch: --bogus` | Unknown option | `racket -l zork/cli -- --help` |
| Racket's help appears, game does not start | (Racket's `--help` text on stdout) | Options given without `--` | `racket -l zork/cli -- --help` |
| Exit 1 at start | `racket: bad switch: --no-notice` | Same | Put options after `--` |
| `restore` ends the game, exit 1 | `zork: strict failure: RESTORE: restoring a saved image is not supported …` then `zork: to save and restore games, start the launcher with --game-save-dir DIR …` | No save directory | Start with `--game-save-dir DIR` |
| `Restored.` but nothing changed | none | No `zork-game.save` in the directory (never saved there) | Check the directory |
| `Restored.` but nothing changed | `zork: the saved game was not restored: game-image-reconstruct: SAVE-time verification differs from the image` | Saved in another time zone without `--fixed-clock`, or a runtime that does not reproduce the game | Restore with the same `TZ` as when saved |
| `Restored.` but nothing changed | `zork: the saved game was not restored: replay restore (checksum): checksum mismatch: the checkpoint was modified or corrupted` | File damaged or edited | Use another save; the file cannot be repaired |
| `Saving.` but warning, exit 1 at end | `zork: the game was NOT saved: SAVE: save directory must be private (mode 0700)` … `zork: 1 game save failed during this session; …` | Directory mode changed (or removed, disk full, write error) during play | Fix it and `save` again; the earlier save is intact |
| Exit 1 at start, nothing printed before it | `zork launcher: pinned game file hash mismatch: 77np.mud in …/patched_confusion`, then ``The game files differ from the pinned sources. Run `racket -l zork/sources` to list the differences; …`` | A game file was changed | Restore the checkout with git, or delete it and `racket -l zork/sources -- fetch` |
| `fetch` refuses, exit 2 | `fetch-sources: git was not found on PATH; install git to fetch the pinned game sources` | No git | Install git |
| `fetch` fails, exit 1 | `fetch-sources: cannot clone … (check the network connection and the URL): …` | Offline or proxy | Retry online, or copy a verified checkout |
| `fetch` refuses, exit 1 | `fetch-sources: refusing to touch the locally modified checkout …` | Changed or extra files in the checkout | Restore with git, or remove and fetch again |
| Session ends, exit 4 | `zork: input ended (EOF) before the game quit` | End of input (Ctrl-D, or piped input ran out) | Type `quit` and `y` to leave normally |
| Unknown Racket problems | varies | Untested Racket version or OS | Use a tested version (7.9 BC, 8.10 BC, 9.3 CS on Linux); report others |

## Running MDL programs

Any file starting with `#lang mdl` is an MDL program; run it with
`racket file.mdl`. The README has two complete, tested examples
([Programming in MDL](../README.md#programming-in-mdl)).

The printing rule (ADR-0067): a `#lang mdl` module behaves like a file
loaded with `FLOAD`. It prints only what it explicitly outputs (`PRINC`,
`PRIN1`, `PRINT`, `CRLF`, …), never the values of its top-level forms.
There is no MDL listener: typing into DrRacket's interactions window for a
`#lang mdl` module is refused. Unsupported constructs stop with an error
instead of being guessed at; the implemented subset is listed in
[MDL-COVERAGE](conformance/MDL-COVERAGE.md).

The same security rule applies: run only MDL code you trust, locally.

## Known limitations

See the README [project status and limitations](../README.md#project-status-and-limitations)
and the release candidate's
[LIMITATIONS](evidence/releases/v0.1.0-rc.1/LIMITATIONS.md) (a draft until
the maintainer approves it). In short: this runs the documented
reconstruction of the December 1977 game, not a pristine tape image; it
is not a complete MDL; only the gated routes through the game are compared
with the reference interpreter.
