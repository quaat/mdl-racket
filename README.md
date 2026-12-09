# MDL-Racket — Historical MDL on a Modern Racket Runtime

[![Harness checks](https://github.com/quaat/mdl-racket/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/quaat/mdl-racket/actions/workflows/ci.yml)
[![MDL language conformance](https://github.com/quaat/mdl-racket/actions/workflows/conformance.yml/badge.svg?branch=main)](https://github.com/quaat/mdl-racket/actions/workflows/conformance.yml)
[![License: MIT-0](https://img.shields.io/badge/license-MIT--0-blue.svg)](LICENSE)
[![Milestone: M4 accepted](https://img.shields.io/badge/milestone-M4%20accepted-brightgreen.svg)](https://github.com/quaat/mdl-racket/tree/m4-accepted)

MDL-Racket is an implementation of **MDL**, the Lisp dialect developed at MIT
in the 1970s on the PDP-10, as a Racket language: `#lang mdl`. It reads and
runs historical MDL source code, implementing the part of the language that
real historical programs need with the semantics documented in the MDL
manual, checked against an executable reference interpreter. It is not yet
a complete MDL (see [status](#project-status-and-limitations)).

Its principal real-world test is the **December 1977 MIT Zork**: the
original MDL source of the game (in a documented reconstruction) runs
unchanged on this runtime, plays to its own 500-point maximum, and matches
the reference interpreter on every gated route.

What this project is **not**:

- not a rewrite or port of Zork: the game logic is the historical MDL code
  of the reconstruction, loaded file by file through its own `FLOAD` chain,
  as under the reference interpreter;
- not a Z-machine interpreter: the 1977 game predates Infocom's Z-machine;
- not a game-specific emulator: the runtime implements MDL primitives, and
  the Zork adapter only launches the game and handles its save files.

> **Status.** Milestones M0–M4 are accepted; M4 (gameplay and persistence)
> was accepted on 2026-11-30 at tag [`m4-accepted`](https://github.com/quaat/mdl-racket/tree/m4-accepted).
> Work on the first release, v0.1.0, is in progress ([#214](https://github.com/quaat/mdl-racket/issues/214),
> [release plan](docs/RELEASE-PLAN.md)). There is no packaged release yet;
> install from a clone as shown below.

## Contents

- [Historical background](#historical-background)
- [Key achievements](#key-achievements)
- [Quick start](#quick-start)
- [Playing Zork](#playing-zork)
- [Save and restore](#save-and-restore)
- [Programming in MDL](#programming-in-mdl)
- [Architecture](#architecture)
- [Historical fidelity](#historical-fidelity)
- [Supported environments](#supported-environments)
- [Project status and limitations](#project-status-and-limitations)
- [Development and contribution](#development-and-contribution)
- [Documentation](#documentation)
- [Credits and licensing](#credits-and-licensing)

## Historical background

**MDL** (also called "Muddle"; the game calls it "MDL (alias MUDDLE)") is a
Lisp descendant created at MIT in the 1970s. It added a rich type system,
user-defined types, uniform vectors, declarations, coroutines and interrupt
handling to the Lisp model, and ran on DEC PDP-10 computers, notably under
the ITS time-sharing system (the recovered Zork files come from ITS tapes).
Its reference is *The MDL Programming Language* by S. W. Galley and Greg
Pfister ([online edition](https://mdl-language.readthedocs.io/), transcribed
by Mark Trapp and Tara McGrew).

**Zork** was written in MDL at MIT from 1977 by Tim Anderson, Marc Blank,
Bruce Daniels and Dave Lebling. The game's own leaflet, as printed by this
runtime, says: *"DUNGEON was created at the Programming Technology Division
of the MIT Laboratory for Computer Science … DUNGEON is written in MDL
(alias MUDDLE)."* The mainframe game later became the basis of Infocom's
commercial Zork trilogy, which was rewritten in ZIL for the Z-machine; that
lineage is not what this project runs.

**The sources.** The MIT Libraries Department of Distinctive Collections
published the 1977 source recovered from the *Tapes of Tech Square*
collection ([MITDDC/zork](https://github.com/MITDDC/zork)). That tree is
incomplete as a playable game. The [mdlzork](https://github.com/heasm66/mdlzork)
project (GitHub user heasm66) reconstructs a playable December 12, 1977
version: it supplies the missing combat code from the 1978 version,
primitives from 1981, a replacement TELL written for Confusion, and a
porting patch (`77patch.mud`) that among other things replaces the game's
save and restore for Confusion. The original files were also edited for
the interpreter (syntax changes such as `OFFSET` to `NOFFSET`, changed
start-up and input code) and in one game rule (`77np.mud`, an `OR` changed to
`AND` that avoids an unwinnable boat case). This
project runs **that reconstruction**, pinned to an exact commit and
verified by SHA-256 for each of its 13 game files. It is a faithful run of
the reconstructed sources, not of a pristine 1977 tape image; the
differences are inventoried in [PROVENANCE](docs/PROVENANCE.md).

**Confusion** is Matthew Russotto's MDL interpreter in C++, "a MDL
interpreter which works just well enough to play the original Zork all the
way through". The patched Confusion in the mdlzork repository is this
project's **executable reference**: every gameplay claim below is a
comparison against a native Confusion run of the same pinned files.

## Key achievements

- **`#lang mdl`.** MDL source files are Racket modules: angle-bracket
  forms, `.X`/`,X` local and global values, FALSE as a type, typed
  structures, NEWTYPE and CHTYPE, segments, declarations, OBLISTs, MDL
  printing, and MDL's own error semantics.
- **Historical source execution.** The 1977 game loads through its own
  `<FLOAD "77loadall.mud">` chain (12 files, 1,229 top-level forms, none
  skipped), initializes with its own SAVE-IT, and is driven by its own
  parser (RDCOM) through a host loop.
- **Native behavioural parity.** 26 gameplay scenarios are compared with
  pinned Confusion at every input prompt (947 replayed prefixes, no
  divergence), covering 36 required gameplay branches.
- **Full completion.** The game is played to its own 500-point maximum
  and rank, both uninterrupted and with a save and restore in a fresh
  process in the middle.
- **M4 formally accepted** on 2026-11-30 (`make m4-accept`, exit 0, 37 of
  37 checks; [record](docs/evidence/M4/M4-CHECK.md)).

## Quick start

Prerequisites for playing: **Racket** and `git`. Developers also need
`make` and Python 3.9 or later (see
[development and contribution](#development-and-contribution)).

> **Tested Racket versions:** 7.9 BC (Debian 11's `racket` package), 8.10
> BC and 9.3 CS (the default download from racket-lang.org is CS). On 9.3
> CS the game checks (`make m4-check`) pass in hosted CI; DrRacket and the
> longest per-turn scenario runs have not been tried on CS yet. Other
> versions are untested; see [supported environments](#supported-environments).

```bash
git clone https://github.com/quaat/mdl-racket.git
cd mdl-racket
raco pkg install --auto --link --name mdl-racket   # registers this clone as a package
racket -l zork/sources -- fetch                    # fetches and verifies the pinned game
racket -l zork/cli                                 # play
```

`racket -l zork/sources -- fetch` clones only the pinned game repository
(mdlzork) into `.cache/upstream/mdlzork` (about 4 seconds on a fast
connection), checks out the pinned commit and checks the 13 game files and
the two help files against their pinned SHA-256 hashes. It refuses a
directory that is not a git repository, a checkout whose remote is not the
pinned one, and a locally modified checkout; it never overwrites local changes.
Run again, it verifies without contacting the network. If an existing
checkout lacks the pinned commit, `racket -l zork/sources -- fetch --update`
fetches it. Exit status 0 means verified, 1 a problem (one line each on
stderr), 2 a usage error or no `git` on `PATH`. No historical source file is
committed to this repository. If the game sources are missing, the launcher
says so and exits with status 2.

Developers use `make sources` instead: it fetches both pinned repositories
(the game and the original MIT source, with Python) and runs the same
verification.

## Playing Zork

**Command line.** Run `racket -l zork/cli` (or `make play` from the clone).
Options follow `--`:

```bash
mkdir -m 700 ~/zork-saves                            # once: a private save directory
racket -l zork/cli -- --game-save-dir ~/zork-saves   # recommended: enables save/restore
racket -l zork/cli -- --fixed-clock 250776000        # reproducible session clock (UTC)
racket -l zork/cli -- --no-notice                    # omit the launcher notice
racket -l zork/cli -- --help
```

A short session (terminal output with the player's commands, from
`racket -l zork/cli -- --fixed-clock 250776000 --no-notice`; the twelve
`… loaded` lines that the game's FLOAD chain prints first are omitted):

```text
Welcome to Dungeon.
This version created December 12.

You are in an open field west of a big white house, with a boarded
front door.
There is a small mailbox here.
>open mailbox
Opening the mailbox reveals a leaflet.
>take leaflet
Taken.
>north
You are facing the north side of a white house.  There is no door here,
and all the windows are barred.
>inventory
You are carrying:
A leaflet
>quit

Your score would be 0 [total of 500 points], in 5 moves.
This score gives you the rank of Beginner.
Do you wish to leave the game? (Y is affirmative): y
```

The 1977 game calls itself *Dungeon*. `help` and `info` print the game's
own help files. Type `quit` and answer `y` to leave.

| Exit status | Meaning |
|---|---|
| 0 | the game quit normally |
| 1 | strict failure (an unsupported construct or a host error), or a game `save` failed during the session (this takes precedence over 0, 3 and 4); message on stderr |
| 2 | usage error (including an unusable `--game-save-dir`, reported before the game starts), or the pinned game sources are missing |
| 3 | the game quit after an MDL error |
| 4 | input ended (EOF) before the game quit |
| 130 | interrupted (Ctrl-C) |

**DrRacket.** In the interactions window:

```racket
(require zork)
(run-zork #:game-save-dir "/home/you/zork-saves")   ; or just (run-zork)
```

Type commands into the input box. `run-zork` starts a fresh game on each
call and returns a `zork-result` when the game ends; it never exits
DrRacket. **Stop** interrupts a running game and leaves DrRacket usable.
Other keyword options: `#:time-zone`, `#:notice?`, `#:input`, `#:output`,
`#:source-root`, and `#:clock` (a clock from `mdl/loader`, for example
`make-fixed-mdl-clock`). Verified by hand on Racket 7.9 BC: `(run-zork)` with
the defaults, quitting, and Stop
([record](docs/evidence/M4/DRRACKET-MANUAL-CHECK.md)). Saving and restoring
from DrRacket is tested only through the same library calls, not yet by hand.

## Save and restore

There are two separate features. Most players want the first.

### The game's own `save` and `restore`

Start with a private save directory, type `save` in the game, quit, and
type `restore` in a later session:

```bash
mkdir -m 700 ~/zork-saves
racket -l zork/cli -- --game-save-dir ~/zork-saves
```

```text
>open mailbox
Opening the mailbox reveals a leaflet.
>take leaflet
Taken.
>north
You are facing the north side of a white house.  There is no door here,
and all the windows are barred.
>save
Saving.
>quit
...
```

```bash
racket -l zork/cli -- --game-save-dir ~/zork-saves   # a new process, later
```

```text
>restore
Restored.
You are facing the north side of a white house.  There is no door here,
and all the windows are barred.
>inventory
You are carrying:
A leaflet
```

- The directory must already exist, be mode `0700`, lie outside
  `.cache/upstream/`, and be given without `..`; a directory outside the
  clone is recommended. A problem with it is reported before the game
  starts (exit status 2; `run-zork` raises `exn:fail:zork-launcher`
  before printing anything). The game has a
  single save slot, as in 1977: the file is `zork-game.save` and each `save`
  replaces it.
- The behaviour follows pinned Confusion: the game resumes at the state of
  the `save` command, the restoring process supplies the random numbers,
  and the real time between sessions counts.
- **Without `--game-save-dir`**, `save` prints `Saving.` but nothing is
  written, and `restore` prints `Restored.` and then ends the game with a
  strict failure (exit status 1); the launcher's notice says so before
  play, and after the failure the launcher says how to enable saving.
  Always pass a save directory if you intend to save. (Whether this mode
  should get a safer default is open in
  [#214](https://github.com/quaat/mdl-racket/issues/214).)
- If a `save` cannot be stored (for example the directory's mode was
  changed, or writing the file failed), the game still prints its own
  `Saving.`, but the launcher says on stderr that the game was **not**
  saved. Play goes on, and the launcher has not replaced your earlier save.
  Try `save` again once the problem is fixed. In the rare case that the
  file was replaced but could not be confirmed on disk, the launcher says
  so: after a system crash, `restore` might bring back the earlier save.
  The command line then exits with status 1 and repeats how many saves
  failed ([#216](https://github.com/quaat/mdl-racket/issues/216)). A save
  directory that now resolves into `.cache/upstream` still ends the session.
- An image saved without `--fixed-clock` in one time zone is refused in
  another, with a diagnostic.
- A session still ends with exit status 1 at its built-in limits: 100,000
  inputs, a 16 MiB transcript, a 4 MiB save image, 256
  restore-then-save generations, or 1,000,000 random-number draws in a
  save's history.

### Host checkpoints (for reproducible sessions)

Host checkpoints are a launcher feature, not part of the game: the launcher
records the session's inputs and replays them deterministically, with the
saved random-number state and a logical clock. They are meant for testing
and reproducible runs.

```bash
mkdir -m 700 checkpoints
racket -l zork/cli -- --save-dir checkpoints --save-slot house --save-after 3
racket -l zork/cli -- --save-dir checkpoints --resume house
```

`--save-after N` writes slot `house` at command prompt number N, counting
from 0, that is after N commands (here, three); `--resume` continues from it
in a new process. A slot name is 1–64 letters, digits, `_` or `-`, starting
with a letter or digit.

Neither feature is historical MDL `SAVE`/`RESTORE` (a whole-interpreter
image that resumes inside the suspended `SAVE` call, manual §11.6). That is
not implemented; general MDL code that calls `RESTORE` gets a strict error
([#204](https://github.com/quaat/mdl-racket/issues/204)).

## Programming in MDL

Any file that starts with `#lang mdl` is an MDL program. Like a file loaded
with `FLOAD`, it prints only what it explicitly outputs (`PRINC`, `PRIN1`,
`PRINT`, `CRLF`, …), never the values of its top-level forms:

```mdl
#lang mdl
;"Functions, conditionals and recursion"
<DEFINE FACT (N)
  <COND (<0? .N> 1)
        (ELSE <* .N <FACT <- .N 1>>>)>>

<PRINC "10! = ">
<PRIN1 <FACT 10>>
<CRLF>

;"LIST, VECTOR and STRING share generic structure operations"
<SETG PRIMES (2 3 5 7 11)>
<PRIN1 <MAPF ,LIST <FUNCTION (X) <* .X .X>> ,PRIMES>>
<CRLF>
<PRIN1 <NTH [A B C D] 3>>
<CRLF>
<PRIN1 <REST ,PRIMES 2>>
<CRLF>
<PRIN1 <LENGTH "MUDDLE">>
<CRLF>
```

```text
$ racket fact.mdl
10! = 3628800
(4 9 25 49 121)
C
(5 7 11)
6
```

Local and global values, optional and auxiliary arguments, loops, FALSE
with a reason, segments, and user-defined types:

```mdl
#lang mdl
<SETG GREETING "Hello">
<DEFINE GREET (WHO "OPTIONAL" (PUNCT "!") "AUX" (MSG ,GREETING))
  <PRINC .MSG> <PRINC ", "> <PRINC .WHO> <PRINC .PUNCT> <CRLF>>
<GREET "PDP-10">
<GREET "Racket" "?">

<DEFINE SUM-TO (N "AUX" (I 0) (TOTAL 0))
  <REPEAT ()
    <COND (<G? .I .N> <RETURN .TOTAL>)>
    <SET TOTAL <+ .TOTAL .I>>
    <SET I <+ .I 1>>>>
<PRIN1 <SUM-TO 100>> <CRLF>

<PRIN1 <OR <MEMQ 9 (1 2 3)> #FALSE ("not found")>> <CRLF>

<SETG L (3 4)>
<PRIN1 (1 2 !,L 5)> <CRLF>
<PRIN1 <+ !,L>> <CRLF>

<NEWTYPE ROOM VECTOR>
<SETG HALL <CHTYPE [<> "Hall"] ROOM>>
<PRIN1 <TYPE ,HALL>> <CRLF>
<PRIN1 <2 ,HALL>> <CRLF>
```

```text
$ racket more.mdl
Hello, PDP-10!
Hello, Racket?
5050
#FALSE ("not found")
(1 2 3 4 5)
7
ROOM
"Hall"
```

Unsupported or erroneous code fails loudly rather than being guessed at.
Calling an undefined function, for example, stops with
`mdl-eval: unassigned or non-applicable MDL operator FOO`. The implemented
subset is tracked construct by construct in
[MDL-COVERAGE](docs/conformance/MDL-COVERAGE.md); see
[limitations](#project-status-and-limitations).

## Architecture

```mermaid
flowchart LR
  subgraph lang["General MDL implementation (mdl/)"]
    reader["Reader<br/>parser.rkt"] --> compiler["Compiler<br/>compiler.rkt"]
    compiler --> runtime["Runtime<br/>runtime/core.rkt<br/>types, primitives, printing,<br/>errors, RANDOM, clock"]
    hashlang["#lang mdl<br/>lang/"] --> reader
    loader["Sessions and FLOAD<br/>loader.rkt"] --> reader
    replay["Deterministic replay<br/>replay.rkt"] --> loader
  end
  subgraph game["Zork integration (zork/)"]
    cli["Launcher<br/>cli.rkt, main.rkt"] --> loader
    persist["Game save, host checkpoints<br/>game-command.rkt, persistence.rkt"] --> replay
    manifest["Pinned file hashes<br/>pinned-game-manifest.rkt"]
  end
  subgraph src["Historical sources (fetched, not bundled)"]
    lock["sources.lock.json"] --> fetch["make sources"]
    fetch --> cache[".cache/upstream/<br/>MITDDC/zork, heasm66/mdlzork"]
  end
  subgraph verify["Verification"]
    confusion["Native Confusion<br/>(built from the pin)"]
    gates["Scenario parity, per-prefix,<br/>completion, conformance corpus"]
    confusion --> gates
  end
  cli -- "reads game files" --> cache
  manifest -. checks .-> cache
  gates -. compares .-> cli
```

- **`mdl/`** is the language: no game-specific behaviour in its primitives.
- **`zork/`** is a thin adapter: it starts a session, runs the game's own
  load chain, and owns save files. It never changes game logic, and MDL
  code never receives a host path or write access.
- **Historical sources** are fetched at pinned commits and checked by
  hash; they are never committed or packaged here.
- **Verification** builds the pinned Confusion natively and compares
  transcripts and game state, prompt by prompt.

## Historical fidelity

- **The MDL manual is the normative specification.** Semantics are
  documented in [SEMANTICS](docs/SEMANTICS.md) before they are implemented,
  with the manual section they follow.
- **Confusion is the executable reference, not the specification.** It is
  used to observe behaviour the manual leaves open, and to check the game.
  Where Confusion is incomplete (for example, HANDLER and EVENT are stubs
  in the pinned build), the manual decides.
- **Discrepancies are investigated, not guessed.** When the manual and
  Confusion disagree: read the manual, record reproducible native probes,
  decide, record the decision and its justification as an ADR in
  [DECISIONS](docs/DECISIONS.md), and add regression tests. Deliberate
  deviations are listed in [DEVIATIONS](docs/conformance/DEVIATIONS.md)
  and in the [M4 record](docs/evidence/M4/R5-MAINTAINER-RECORD.md).
- **Strictness.** An unknown construct is an error, never an implicit
  `nil` or no-op. The game's source is never patched to suit the runtime,
  and no Zork-specific behaviour goes into general MDL primitives.

## Supported environments

Only configurations with recorded evidence are listed.

| Configuration | Evidence | Status |
|---|---|---|
| Linux x86_64, Racket 7.9 BC | full local M4 acceptance gate; manual DrRacket checks | verified |
| Linux x86_64, Racket 8.10 BC (`racket/racket:8.10-bc` container) | hosted CI: smoke tests and conformance on every push; native reference scenarios on pull requests; `mdl-vscode` runtime/listener/debugger CI | verified (CI) |
| Linux x86_64, Racket 8.14 CS | `mdl-vscode` hosted CI & release gates (`real-runtime`, `real-listener`, `real-debugger`, `package-and-verify`) | verified (CI) |
| Linux x86_64, Racket 9.3 CS (`racket/racket:9.3` container, pinned by digest) | hosted CI: smoke tests on every push ([#181](https://github.com/quaat/mdl-racket/issues/181) fixed); pinned-source tests and `make m4-check` (all four M4 terms PASS) on pull requests ([#230](https://github.com/quaat/mdl-racket/pull/230)). Not run on CS: the per-turn scenario runs (`make m4-scenarios-per-prefix`), DrRacket | verified (CI) |
| Windows x86_64, Racket 8.14 CS | `mdl-vscode` hosted CI & release gates (`real-runtime`, `real-listener`, `real-debugger`) | verified (CI) |
| macOS | not run in hosted CI (runner queue timeouts) | not verified |

Which configurations the v0.1.0 release requires is decided in the
release work ([#214](https://github.com/quaat/mdl-racket/issues/214)).

## Interactive Listener, Native Debugger, and Capabilities

MDL-Racket provides host-facing protocol entry points for IDE and tooling integration (used by `quaat/mdl-vscode` `v0.7.1+`):

- **Capability reporting (`racket -l mdl/capabilities`)**: emits JSON describing `packageVersion`, `racketVersion`, `racketVm`, `persistentSession`, `protocolVersions`, `supportedLoadModes`, `debugSupported`, `debugProtocolVersions`, and bounded protocol limits.
- **Persistent interactive listener (`racket -l mdl/listener-protocol -- ROOT`, library API `mdl/listener`)**: a framed JSON stdio protocol for editors and tools that evaluates MDL forms in a persistent session preserving ATOM identities, OBLISTs, global bindings, functions/macros, channels, and incremental read-time evaluation (`%`), with `PRIN1` result printing, evaluation interruption, and request-correlated `READSTRING` input. `#lang mdl` modules themselves remain non-printing, and DrRacket's interactions window for `#lang mdl` files remains disabled (ADR-0067).
- **Native source-level debugger (`racket -l mdl/debug-protocol`)**: supports `#lang mdl` and historical `FLOAD` programs with line breakpoints, `stepIn`/`stepOver`/`stepOut`, `pause`/`continue`, and dynamic activation-frame inspection (`Locals`, `Globals`, `OBLISTs`).
- **Using a local checkout without modifying your package registry**: pass `-S /path/to/mdl-racket` before `-l mdl/capabilities`, `-l mdl/listener-protocol`, or `-l mdl/debug-protocol` (or install as a local package with `raco pkg install --auto`).
- **Editor-driven listeners**: the listener protocol is what the VS Code extension's *MDL Listener* and the standalone `mdl-repl` terminal REPL of [`quaat/mdl-vscode`](https://github.com/quaat/mdl-vscode) use; GNU Emacs runs `mdl-repl` in a `comint` buffer (`M-x mdl-repl`). These are interactive MDL listeners in the historical sense (persistent globals, `DEFINE`, `FLOAD`-mode loading). DrRacket is a different front end: it runs `#lang mdl` modules but does not offer MDL interaction in its interactions window.

## Project status and limitations

| Milestone | Scope | Result |
|---|---|---|
| M0 | pinned sources, native Confusion reference, approved golden transcript | accepted |
| M1–M2 | reader, core semantics, control flow, declarations | accepted |
| M3 | the 1977 game loads, initializes and starts interactively | accepted |
| M4 | gameplay parity, persistence, 500-point completion | accepted, tag `m4-accepted` |
| v0.1.0 | installable, documented release ([plan](docs/RELEASE-PLAN.md)) | in progress |

**Zork readiness is not MDL conformance.** M4 shows that the runtime runs
one large historical program faithfully. The MDL language as a whole is
tracked separately: on the manual-example corpus 74 checks pass and 14 are
known gaps, and most manual constructs are not yet covered
([conformance status](docs/conformance/STATUS.md), epic
[#177](https://github.com/quaat/mdl-racket/issues/177)).

Known limitations, in brief:

- No historical `SAVE`/`RESTORE` continuations (#204); MDL `OPEN` is
  read-only against an allowlist, and MDL code cannot write files.
- A `#lang mdl` file runs like a loaded file and prints only its explicit
  output; typing into DrRacket's interactions window for such a file is
  refused (ADR-0067). Interactive evaluation is provided by editor-driven
  listeners over `mdl/listener-protocol` (VS Code, `mdl-repl`, Emacs), not by
  DrRacket's `#%top-interaction`; loading a `#lang mdl` module into such a
  persistent listener is refused (`UNSUPPORTED_MODE`). Printing a
  VECTOR with `PRIN1` is not yet supported.
- Historical nested `LISTEN`, `FRAME`/`ERRET` error-frame recovery, interrupts,
  coroutines, locatives, explicit `EVAL` environments, and some property and
  association semantics are incomplete (#177).
- Native MDL testing framework support is not yet part of `mdl-racket` `main`.
- The 36 gated gameplay branches are a minimum contract, not exhaustive
  coverage; other paths through the game are not gated (#215).
- **Security model: local, single-user use only.** Never expose the runtime
  as a shared or networked MDL execution service: a hostile program can
  exhaust host memory ([#120](https://github.com/quaat/mdl-racket/issues/120)).
  Save files are trusted to their owner; checksums detect corruption, not
  tampering.

## Development and contribution

Contributions are welcome: MDL semantics, conformance tests, Racket CS
support, documentation and historical research. Developer prerequisites
add `make`, Python 3.9 or later with `pytest` and `pexpect`
(`python3 -m pip install -r requirements.txt`) and, for the native
reference, `g++`, `perl` and `libgc-dev`.

```bash
make doctor             # report the toolchain
make test               # Racket and Python unit tests
make sources            # both pinned repositories (Python), then the same verification
make test-historical    # tests that need the pinned sources
make test-manual        # MDL manual example corpus
make reference-build    # build pinned Confusion
make m4-check           # gameplay gate: scenario parity, reliability, playable, completion
```

`make m4-check` runs every gameplay scenario (about 19 minutes in recent
local runs); `make m4-scenarios-per-prefix` re-runs each scenario from every
input prefix and takes far longer (the formal M4 acceptance run, both
together, took 2 h 9 min). The per-prefix protocol is required for changes
to the runtime, scenario execution, persistence or the game adapter. See
[TESTING](docs/TESTING.md).

Rules for changes, summarized from [AGENTS.md](AGENTS.md): document the
semantics and tests before implementing a construct; write failing tests
first; keep unknown constructs strict; never modify the fetched upstream
sources; record evidence for each gate. Much of the development uses AI
coding agents under that contract, with fixed roles, isolated worktrees
and independent review of every significant change; the agent
definitions are in [`.claude/agents/`](.claude/agents/) and the handover
guide in [CODEX_START](docs/CODEX_START.md).

## Documentation

| Topic | Document |
|---|---|
| Playing, saved games, security model, troubleshooting | [USER-GUIDE](docs/USER-GUIDE.md) |
| Current status and gate results | [STATUS](docs/STATUS.md) |
| Release plan (v0.1.0) | [RELEASE-PLAN](docs/RELEASE-PLAN.md) |
| Milestone plan and gates | [PLAN](docs/PLAN.md), [POST-M4-PLAN](docs/POST-M4-PLAN.md) |
| MDL semantics as implemented | [SEMANTICS](docs/SEMANTICS.md) |
| Architecture decisions (ADRs) | [DECISIONS](docs/DECISIONS.md) |
| Architecture overview | [ARCHITECTURE](docs/ARCHITECTURE.md) |
| Testing and reference comparison | [TESTING](docs/TESTING.md) |
| Source provenance and rights | [PROVENANCE](docs/PROVENANCE.md) |
| Language conformance | [conformance/STATUS](docs/conformance/STATUS.md), [MDL-COVERAGE](docs/conformance/MDL-COVERAGE.md), [DEVIATIONS](docs/conformance/DEVIATIONS.md) |
| M4 acceptance | [M4-CHECK](docs/evidence/M4/M4-CHECK.md), [maintainer record](docs/evidence/M4/R5-MAINTAINER-RECORD.md) |
| Project history, milestone reports | [HISTORY](docs/HISTORY.md), [evidence/](docs/evidence/) |
| Agent development contract | [AGENTS.md](AGENTS.md) |

## Credits and licensing

- **Zork / Dungeon** (1977): Tim Anderson, Marc Blank, Bruce Daniels and
  Dave Lebling, MIT. Source published by the MIT Libraries Department of
  Distinctive Collections ([MITDDC/zork](https://github.com/MITDDC/zork)),
  released under MIT-0 *to the extent MIT holds rights*.
- **Reconstruction**: [heasm66/mdlzork](https://github.com/heasm66/mdlzork).
  The reconstruction repository declares no licence of its own, and it
  contains material from 1978 and 1981 and from Confusion's author, so
  MIT's MIT-0 grant for the 1977 tape files does not by itself cover the
  files you play.
- **Confusion**: Matthew Russotto; the patched build in mdlzork. GPLv3.
- **MDL**: *The MDL Programming Language*, S. W. Galley and Greg Pfister,
  MIT Laboratory for Computer Science; online transcription by Mark Trapp
  and Tara McGrew.

**What this repository distributes:** the MDL-Racket runtime, the Zork
launcher and adapter, tests, tools and documentation, under
[MIT-0](LICENSE). It does **not** contain or distribute the historical game
sources or Confusion: `make sources` fetches them from their own
repositories, under their own terms, and the native reference is built
locally from the fetched source. Tests and evidence do contain recorded game
output (from this runtime and from Confusion) and short source excerpts,
kept for verification; like the game text quoted in this README, they are
not relicensed under MIT-0, nor are the names "Zork" and "Dungeon". The
MIT-0 licence of this repository does not extend to the fetched material; see [PROVENANCE](docs/PROVENANCE.md)
before redistributing anything that includes it.
