# Known limitations: v0.1.0-rc.1 (DRAFT, prepared by the orchestrator)

Prepared 2026-11-30 for review. Not approved: the maintainer acknowledges
these limitations, or asks for changes, in this candidate's
`MAINTAINER-RECORD.md`. Sources: the README section
[Project status and limitations](../../../../README.md#project-status-and-limitations),
[RELEASE-PLAN](../../../RELEASE-PLAN.md) and the M4 record
([R5-MAINTAINER-RECORD](../../M4/R5-MAINTAINER-RECORD.md)). Stage A to F
work still open will change this list; the list is final only at the
qualified commit.

## Scope

- **Zork readiness is not MDL conformance.** M4 shows that the runtime runs
  one large historical program faithfully. On the manual-example corpus
  74 checks pass and 14 are known gaps; most manual constructs are not yet
  covered (`docs/conformance/STATUS.md`, #177).
- The 36 gated gameplay branches are a minimum contract, not exhaustive
  coverage; other paths through the game are not gated (#215).
- The semantic deviations accepted for M4 apply unchanged, with the scope
  stated in the M4 record.

## Language and runtime

- No historical `SAVE`/`RESTORE` continuations (#204). MDL `OPEN` is
  read-only against an allowlist; MDL code cannot write files.
- No interactive MDL listener. A `#lang mdl` file runs like a loaded file
  and prints only its explicit output (ADR-0067). Printing a VECTOR with
  `PRIN1` is not yet supported.
- Interrupts, coroutines, locatives, explicit `EVAL` environments and some
  property and association semantics are incomplete (#177).

## Security model

- Local, single-user use only. The runtime must not be exposed as a shared
  or networked MDL execution service: a hostile program can exhaust host
  memory (#120).
- Save files are trusted to their owner. Checksums detect corruption, not
  tampering. The save-directory mode checks (0700) are POSIX-specific.

## Environments

- Proposed support matrix (RELEASE-PLAN Stage B): Linux x86_64 with Racket
  8.10 BC and 9.3 CS (hosted CI, required) and 7.9 BC (local, reported,
  not required). macOS and Windows are unsupported until tested.

## Release checks not yet real

The release manifest marks the packaging and licensing checks
`pending-stage-F`. Until each is a real check, `make release-check` reports
it NOT RUN and no platform qualifies. The installation check covers the
README's linked install of a clone, not an install from a packaged
artifact. The usability check is automated only: the manual DrRacket check
is not part of it.
No artifact, `SHA256SUMS` or `PROVENANCE.json` exists for this candidate
yet (packaging is Stage F).
