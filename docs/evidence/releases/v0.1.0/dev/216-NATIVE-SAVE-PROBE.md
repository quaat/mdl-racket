# #216 native probe: pinned Confusion when the player's `save` cannot write

Observation only. No implementation, test, script or Makefile was changed.
Nothing under `.cache/upstream/` was written: mdli always ran in a fresh
disposable copy of the game directory (or an empty directory) under
`$TMPDIR`. The driver hashes the upstream game directory before and after
the run and recorded `upstream_game_unchanged: true`.

| Item | Value |
|---|---|
| Date | 2026-11-30 |
| Repository base | `5ed50d6` (main), branch `evidence/216-native-save-probe` |
| Interpreter | `.cache/build/confusion_patched/mdli`, sha256 `6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789` (same binary as S5, `docs/evidence/M3/S5-SAVE-FRONTIER.md`) |
| mdlzork (sources.lock.json) | `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3` (checked-out HEAD identical) |
| mit_zork (sources.lock.json) | `d94501340842e006791fce0757dc0043b8ec8916` |
| Clock | `scripts/reference/fixed_time.c` compiled into `$TMPDIR`, `MDL_FIXED_EPOCH=250776000`, `TZ=UTC` (as `scripts/boot_reference.py`) |
| Child env | `PATH=/usr/bin:/bin LANG=C TZ=UTC MDL_FIXED_EPOCH=250776000 LD_PRELOAD=<shim>` only |
| Host | Linux 5.10, uid 1000 (not root), Python 3.9.2, gcc 10.2.1; run inside the session's bubblewrap sandbox |

## Files

- `216-native-save-probe.py`: the driver (stdlib only, `python3 -I`).
- `216-native-save-probe-reference.json`: full evidence: per case the stdin,
  separate stdout and stderr, exit status, SAVEFILE state (lstat mode,
  size, SHA-256, `ls -la`) before and after, every file of the copy whose
  hash changed, and the stdout split at the game's `>` prompts.

## Commands

```
python3 -I docs/evidence/releases/v0.1.0/dev/216-native-save-probe.py \
    --cache-root <main checkout that holds .cache/>
# driver exit 0; every mdli process exit 0; no timeouts
```

(`--cache-root` is needed only because the worktree has no `.cache/`.)
A second run to a scratch file gave byte-identical stdout, stderr and exit
status for all 16 cases. Only the save-image bytes differ between runs
(Confusion's heap image is not reproducible, as S5 already found).

Protocol per case: copy
`.cache/upstream/mdlzork/mdlzork_771212/patched_confusion` to
`$TMPDIR/mdl-216-probe-*/case-<id>-<name>`, prepare `SAVEFILE/`, run
`mdli` with that copy as cwd, and pipe in `run.mud`'s entry forms
(`<FLOAD "77loadall.mud">`, `<SAVE-IT>`) followed by the player commands,
then EOF. Every run ends with stderr `Error: Unexpected EOF`
(`mdl_read.cpp:280`, stdin exhausted at the next READSTRING) and exit 0.
Confusion's exit status is 0 in every case, so the exit code carries no
signal here. Every boot also rewrites `MDL/MADADV.SAVE` (SAVE-IT,
`77rooms.mud:8-9`). That is expected and is the only other file change
recorded.

Command lists:

- Case 1: `look`, `open mailbox`, **`save`**, `take leaflet`, `inventory`, `restore`, `inventory`, `look`.
- Cases 2-7: `look`, `open mailbox`, `take leaflet`, **`save`**, `look`, `inventory`, `drop leaflet`, `restore`, `inventory`, `look`.
  After `restore`, three states can be told apart:
  - leaflet held: this session's image was restored;
  - leaflet in the mailbox: the prior image from case 1 was restored;
  - leaflet on the ground: no restore happened.
- R1/R2: `look`, `open mailbox`, `take leaflet`, `restore`, `inventory`, `look`.

## Results: game cases (patched DO-SAVE / DO-RESTORE)

"Prior image" means the case-1 `ZORK.SAVE`, 874,938 bytes, sha256
`87187c70…0b30f73a`. In every case below, the session continued after
`save` and after `restore`: every later command was answered, and the
final prompt was followed by `Beg pardon?` and then EOF.

| Case | Setup | `save` output | stderr (besides EOF) | SAVEFILE after | Prior save preserved | `restore` output, then `inventory` / `look` | SAVE return (inferred, see 8) |
|---|---|---|---|---|---|---|---|
| 1 | `SAVEFILE/` 0755, no ZORK.SAVE | `Saving.` | none | new `ZORK.SAVE` 0644, 874,938 B | n/a | `Restored.` + room description incl. `The mailbox contains: A leaflet` / `You are empty handed.`: the save point was restored | `"SAVED"` |
| 2 | `SAVEFILE/` missing | `Saving.` | none | still missing | n/a | `Restored.` only / `You are empty handed.`, `There is a small leaflet here.`: no restore | `#FALSE ()` |
| 3 | `SAVEFILE/` 0555, empty | `Saving.` | none | still empty | n/a | `Restored.` only / leaflet on the ground: no restore | `#FALSE ()` |
| 4 | `SAVEFILE/` 0555, prior image 0644 | `Saving.` | none | `ZORK.SAVE` **overwritten**: 874,922 B, sha `81cbcf6b…`, mode 0644 | **no** | `Restored.` + room description / `You are carrying: A leaflet`: **the new image was restored** | `"SAVED"` |
| 4b | `SAVEFILE/` 0555, prior image 0444 | `Saving.` | none | unchanged (sha `87187c70…`) | yes | `Restored.` + description with `The mailbox contains: A leaflet` / `You are empty handed.`: **the prior image was restored** | `#FALSE ()` |
| 5 | `SAVEFILE/` 0755, prior image 0444 | `Saving.` | none | unchanged (sha `87187c70…`, 0444) | yes | as 4b: **the prior image was restored** | `#FALSE ()` |
| 6 | `SAVEFILE/ZORK.SAVE` is an empty directory | `Saving.` | `Unable to read built_in table -1` (printed at `restore`) | unchanged (still an empty dir) | n/a | `Restored.` only / leaflet on the ground: no restore | `#FALSE ()` |
| 7 | `SAVEFILE/ZORK.SAVE` → symlink to `/dev/full` | `Saving.` | `Didn't find built-in table`, `Unable to read built_in table -1` (printed at `restore`) | unchanged symlink | n/a | `Restored.` only / leaflet on the ground: no restore | `"SAVED"` (write failure not detected) |
| R1 | prior image truncated to its first 437,469 B | (no save) | `Failed to fixup object 32706 (type 0)` | unchanged | n/a | `Restored.` only / `You are carrying: A leaflet`: no restore, state intact | n/a |
| R2 | prior image, mode 0000 | (no save) | none | unchanged | n/a | `Restored.` only / leaflet still held: no restore | n/a |

Excerpt, case 3 (the same text appears in cases 2, 6 and 7). Lines prefixed
`>` are the inputs as piped in; mdli does not echo them.

```
> take leaflet      Taken.
> save              Saving.
> look              You are in an open field west of a big white house, with a boarded
                    front door.
                    There is a small mailbox here.
> inventory         You are carrying:
                    A leaflet
> drop leaflet      Dropped.
> restore           Restored.
> inventory         You are empty handed.
> look              You are in an open field west of a big white house, with a boarded
                    front door.
                    There is a small leaflet here.
                    There is a small mailbox here.
```

Excerpt, case 1 (successful restore). After `Restored.` the room description
is printed by RDCOM's `ROOM-INFO T` (`77rooms.mud:606-608`), which LISTEN
re-enters through `,REP` after the longjmp:

```
> restore           Restored.
                    You are in an open field west of a big white house, with a boarded
                    front door.
                    There is a small mailbox here.
                    The mailbox contains:
                     A leaflet
```

## Results: case 8, the SAVE / RESTORE primitives directly

Forms typed at LISTEN, one per line:

```
<PRIN1 <SAVE "<SAVEFILE>ZORK.SAVE">>
<PRIN1 <TYPE <SAVE "<SAVEFILE>ZORK.SAVE">>>
<PRIN1 "before-restore">
<PRIN1 <RESTORE "<SAVEFILE>ZORK.SAVE">>
<PRIN1 "after-restore">
```

Each value shows twice in stdout: once from PRIN1 and once from LISTEN
printing the form's value. The "g" variants first ran
`<FLOAD "77loadall.mud">` (the game is loaded but not started). The "b"
variants ran a bare mdli in an empty directory that contains only
`SAVEFILE/`.

| Case | Condition | SAVE value | TYPE | RESTORE value | stderr (besides EOF) | File after |
|---|---|---|---|---|---|---|
| 8.1g / 8.1b | 1: `SAVEFILE/` writable | `"SAVED"` | `STRING` | none: no output for that form, then `"after-restore"` (longjmp to toplevel; reading continues with the next form) | none | ZORK.SAVE written (874,457 B / 12,854 B) |
| 8.3g / 8.3b | 3: `SAVEFILE/` 0555 | `#FALSE ()` | `FALSE` | `#FALSE ()` | none | nothing created |
| 8.7g / 8.7b | 7: ZORK.SAVE → `/dev/full` | `"SAVED"` | `STRING` | `#FALSE ()` | `Didn't find built-in table` / `Unable to read built_in table -1` | symlink unchanged |

The FALSE has no payload: `#FALSE ()`. It carries no reason string, file
name or errno.

## Source citations (Confusion, `.cache/build/confusion_patched/`; GPLv3, paraphrased)

- **SAVE** is `macros.cpp:7308-7347`. It builds the path from the decoded
  file spec (`<SAVEFILE>ZORK.SAVE` becomes `<cwd>/SAVEFILE/ZORK.SAVE`,
  `mdl_build_pathname`, `macros.cpp:1255-1279`). It then calls
  `fopen(pathname, "wb")` (`:7339`), so an existing file is truncated
  **before** anything is written: no temporary name, no rename.
  - If the open succeeds, it calls `mdl_write_image(f, NULL)` (`:7342`,
    a `void` function), then `fclose(f)` with the result ignored, and
    returns `"SAVED"` (`:7344`).
  - If the open fails, it returns `&mdl_value_false` (`:7346`), the
    shared empty FALSE (`macros.cpp:66`). Nothing is printed and errno is
    not reported.
  - SAVE-EVAL (`:7349-7390`) is identical apart from the save argument.
- **Image writer** is `mdl_binary_io.cpp:1273-1327`. It returns `void`.
  The per-item writers return the `fwrite` count (`mdl_write_encint`,
  `:117-164`), but `mdl_write_mdl_value` (`:422-478`) and the table
  writers discard it. `mdl_write_rawstring` (`:601-610`) ignores
  `fputc`/`fwrite`. Nothing calls `ferror`. As a result an `ENOSPC` (or any
  other) write error and an `fclose` error are not detected (observed in
  case 7 and 8.7).
- **RESTORE** is `macros.cpp:7392-7429`. It calls `fopen(pathname, "rb")`
  (`:7421`).
  - If the open fails (missing file, or mode 0000), it returns `#FALSE ()`
    silently (`:7428`).
  - Otherwise it calls `mdl_read_image` (`:7424`). If that returns false,
    RESTORE closes the file and returns `#FALSE ()`.
  - A successful `mdl_read_image` never returns.
- **Image reader** is `mdl_binary_io.cpp:1329-1621`. It reads the whole
  file and fixes up pointers into **new, temporary** tables. Every failure
  before `:1573` ("RESTORE is committed after this point") prints a
  diagnostic to stderr and returns false. The live heap is untouched until
  then. Diagnostics observed:
  - `Didn't find built-in table` (`:1207`)
  - `Unable to read built_in table %d` (`:1349`)
  - `Failed to fixup object %zd (type %d)` (`:1533`)

  After `:1573` it swaps in the new tables, reopens channels numbered
  above 2, and longjmps to the toplevel frame (`:1619`).

  Source-only remark (not exercised): three late failure paths
  (`:1542`, `:1548`, `:1570`) `return -1` from this `bool` function. The
  value -1 converts to true, so RESTORE would return `"RESTORED"` without
  having swapped state. None of the probes reached them.
- **Toplevel after a restore** is `macros.cpp:3718-3745`. LISTEN
  (`:3686-3694`) applies the current GVAL of `REP` (RDCOM in the game)
  again, which reprints the room.
- **Game code**:
  - `77loadall.mud:9-10` loads `77rooms.mud`, then `77patch.mud`. The
    active definitions are therefore the patched ones.
  - DO-SAVE (`77patch.mud:9-11`) stores SAVE's result in MSG, never tests
    it, and always prints `Saving.`.
  - DO-RESTORE (`77patch.mud:13`) prints `Restored.` **before** calling
    RESTORE, and ignores the result.
  - The verbs are bound at `77dung.mud:2898` (`SAVE`) and `:2900`
    (`RESTO`).
  - When RESTORE returns `#FALSE ()`, RDCOM (`77rooms.mud:631-640`) prints
    nothing more: `Nothing happens.` is suppressed because TELL already set
    TELL-FLAG.
  - The overridden original DO-SAVE (`77rooms.mud:377-403`) had
    `Save failed.` and `Can't open channel for save.` branches. These are
    dead under `77loadall.mud`.
- **Manual** (§11.6.1/§11.6.2,
  <https://mdl-language.readthedocs.io/en/latest/11-input-output/>):
  - SAVE "saves the entire state … and then returns "SAVED"". The manual
    gives no failure value.
  - In the ITS version the file is written under a temporary name and
    renamed only when complete, "to prevent losing a previous SAVE file".
  - RESTORE "never returns (unless it gets an error)".

## Findings (observed)

1. The game's `save` always prints exactly `Saving.`, whether or not
   anything was written (cases 1-7). The game shows no failure text.
   Confusion prints nothing to stderr for a failed SAVE.
2. When the file cannot be opened for writing, SAVE returns `#FALSE ()`
   with no payload: a missing directory, a non-writable directory with no
   existing file, a read-only existing file, or a directory in place of
   the file (cases 2, 3, 4b, 5, 6, 8.3).
3. A write failure after a successful open is not detected. With
   ZORK.SAVE pointing to `/dev/full`, SAVE returns `"SAVED"` (8.7) and the
   game prints `Saving.` (7). The `ENOSPC` itself was inferred from
   `/dev/full` semantics; this host has no strace, but `echo x > /dev/full`
   fails with "No space left on device" here.
4. In all cases the session continued normally after a failed save and
   after a failed restore. No error, no LISTEN level change, no exit.
   mdli's exit status was 0 in every case, including the successful ones.
5. The prior save is preserved exactly when `fopen("wb")` fails (4b, 5).
   A later `restore` then restores the **prior** image. A non-writable
   directory does **not** protect an existing writable `ZORK.SAVE`
   (case 4): the file is truncated and overwritten in place, and `restore`
   then loads the new image. No temporary file or rename is used, unlike
   the manual's description of ITS.
6. A failed `restore` prints `Restored.` anyway (DO-RESTORE prints before
   calling RESTORE), and the game state is left unchanged:
   - missing directory or file, or mode 0000: no stderr;
   - a directory, `/dev/full`, or a truncated image: a Confusion
     diagnostic on stderr.

   A successful restore is visible only because `Restored.` is followed by
   a fresh room description.
7. A truncated image (R1) is rejected before RESTORE commits. Live state
   is intact (the leaflet is still held).

Implications for #216: pinned Confusion has no failed-SAVE path worth
matching for the player. Its native behaviour is a silent `Saving.`, the
session continues, and the prior save is destroyed whenever the existing
file is writable.

## Not observed / limits

- The `ENOSPC` errno and the `fclose` result were not observed at syscall
  level, because no strace/ltrace/gdb is available. Only the outcome was
  observed (`"SAVED"`, no file data, an unreadable image on restore).
- No disk-full condition on a real filesystem (only `/dev/full`), and no
  partial write of an existing image.
- Root or `CAP_DAC_OVERRIDE` behaviour was not probed. The run was as
  uid 1000; chmod restrictions did take effect, as cases 3/4b/5 confirm.
- The `return -1` restore paths (`mdl_binary_io.cpp:1542/1548/1570`) were
  not reached.
- Input was piped, not a PTY, so the stdout and stderr ordering relative
  to each other is not captured. Each stderr line is attributed to its
  printing source line above.
