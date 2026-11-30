# Post-M4 development plan

Prepared 2026-11-29 with the final M4 integration. Three workstreams, kept
separate. Each list is in priority order. Nothing here is a commitment to a
date. An item becomes work when it has an issue, a reference probe and a
failing test.

Rules that carry over from M4 into all three:

- The MDL manual is the normative language specification. Pinned Confusion
  is an executable reference that may be incomplete. Where they disagree,
  investigate and record a deliberate decision in `docs/DECISIONS.md`.
- General MDL work stays independent of the Zork adapter under `zork/`.
- No original game logic is altered to make a test easier.
- No MDL execution service is exposed while #120 is open.

Order of work (maintainer, 2026-11-29): formal M4 acceptance, then
workstream A, the release (#214), as the primary focus. Workstreams B (#215)
and C (#177) continue separately and do not gate the release.

## A. Zork release readiness

Refined on 2026-11-30, after the M4 acceptance, into stages, findings and
acceptance criteria in [RELEASE-PLAN](RELEASE-PLAN.md); the release
acceptance mechanism is ADR-0066. The table below is the original list.

Goal: a stable release candidate of the pinned December 1977 game that a
person can install and play from the documentation alone.

| # | Item | Notes |
|---|---|---|
| A1 | Reproducible installation and source acquisition | `make sources` from a clean clone on a machine with no cache; verify both pins and the 13 game-file hashes; document network needs and the offline path. The game sources and Confusion are fetched, never bundled. |
| A2 | Supported Racket versions and platforms | Local work uses Racket 7.9 BC; hosted CI uses 8.10 BC. Add a CS build to CI. #181 (empty custom-port writes on Racket 9.3 CS) blocks DrRacket on current CS and must be fixed or documented first. State the supported matrix. |
| A3 | CLI and DrRacket usability | `racket -l zork/cli`, exit codes, the launcher notice, Ctrl-C, EOF. One documented way to start, save, quit and resume. |
| A4 | User-facing persistence documentation | Two different features with different semantics: the game's `save`/`restore` with `--game-save-dir` (restoring process's RNG, downtime counted) and host checkpoints with `--save-dir` (saved RNG, logical clock). One image slot per game save directory. Explain both without internal vocabulary. |
| A5 | Release packaging and reproducible smoke test | A tagged release; a smoke script that boots, plays a short fixed route, saves, restores in a fresh process and quits, comparing with the committed transcript. Licence review of what is shipped: the runtime is MIT-0; Confusion (GPLv3) and the game sources stay external. |
| A6 | Security and operational limits, stated | Local single-user use only. The save directory's same-UID trust boundary; checksums are integrity, not authentication. #120 (huge constructor lengths abort the VM) blocks any shared or networked service. |
| A8 | Persistence robustness (#216). **Required before A7** by maintainer decision. | After a recoverable host storage failure during the game's `save`: keep the session, give an unambiguous diagnostic, preserve the previous valid save. Internal invariant violations, unsafe runtime states and resource-limit exhaustion stay strict. Probe pinned Confusion's behaviour first. Filesystem confinement, security boundaries and MDL error semantics are not weakened. |
| A7 | Release candidate | Cut only after A1–A6 **and A8** are done, from a mainline revision that passes the release requalification below. A8 (#216) is a hard prerequisite, not a follow-up. |

Dependency order: A1 to A6 and A8 in any practical order (the maintainer's
priority is installation, Racket CS, CLI and DrRacket usability including
#218, persistence robustness, documentation, packaging), then A7. The item
numbers are identifiers, not a sequence.

### Requalifying later changes against the M4 acceptance

The M4 acceptance is bound to one revision. `make m4-accept` reports
M4_ACCEPTED PASS only where the committed R5 record's reviewed commit
differs from the checked commit by the record, its manifest pointer and
documentation (ADR-0063). Release work will change the runtime, the
launcher and the tests, so on every later revision `make m4-accept` will
report M4_ACCEPTED NOT YET and exit 3, naming the changed files. That is
the mechanism working. It is not a regression, and it is not to be made to
pass by editing the M4 record.

- **The M4 record is preserved.** `docs/evidence/M4/R5-MAINTAINER-RECORD.md`
  and its reviewed commit are never edited, re-dated or re-pointed. The
  accepted revision is identified by its commit and by the annotated tag
  `m4-accepted` (created 2026-11-30, never moved).
- **Every change after acceptance** must keep the four technical terms:
  `make m4-check` exits 0 with SCENARIO_PARITY, GAMEPLAY_RELIABILITY,
  PLAYABLE and FULL_COMPLETION PASS. The hosted reference job runs
  `make m4-check` on each pull request, but it reports GAMEPLAY_RELIABILITY
  as NOT RUN, because it runs the two launcher sub-checks in an earlier
  step and skips them there; the full four-term result comes from a local
  `make m4-check`. A change that touches the runtime, the scenario
  runner, the game adapter or persistence also runs the per-prefix
  protocol (`make m4-scenarios-per-prefix`) before merge.
- **A release candidate is requalified as a whole.** On the candidate
  revision: the full command list of the M4 final verification, with
  `make m4-accept` expected to exit 3 with all 37 or more checks PASS and
  M4_ACCEPTED NOT YET for one reason only, the revision binding; the same
  on each supported Racket (BC and CS); and a new, separate maintainer
  record for the release, citing the M4 record as its baseline. How that
  release record is declared and checked (a release manifest and gate of
  its own, so that the M4 requirement list stays as accepted) was set by
  the maintainer on 2026-11-30 and is designed in ADR-0066
  (`make release-check`, `make release-accept`,
  `docs/evidence/releases/<version>/`).
- **Changes to what M4 requires** (a new gameplay baseline version, a new
  accepted deviation) remain maintainer decisions recorded in ADR-0063 and
  in a baseline approval; they do not alter the M4 record either.

## B. Extended gameplay fidelity

Starting point: `docs/evidence/M4/COMPLETION-BRANCH-DISPOSITIONS.md`, the
`full_completion_backlog` in `docs/evidence/M4/gameplay-branches.json` and
`docs/evidence/M4/completion-source-inventory.json`. Every row below is
currently **not gated**. "Native observed" means a native transcript exists
in the evidence; everything else is an assumption until probed. Line
numbers are in the pinned `patched_confusion` sources.

Method for each: a native probe in a disposable game copy, a route file of
ordinary player commands, a Racket test comparing transcript and
checkpoints, then a new required branch through a baseline version bump
that the maintainer approves. Where the outcome depends on RANDOM, use
several naturally derived START seeds (different boot epochs) and record
each seed's provenance. Never search for a seed to force an outcome without
recording that it was a search, and never patch the game.

| # | Path | Source | Reachability | Native status | Proposed test |
|---|---|---|---|---|---|
| B1 | SPHIN expiry: poison death in the cage | `77act3.mud:243` SPHERE-FUNCTION | ordinary play (wait in the cage) | observed once (ungated probe, 600-line prefix) | promote the existing probe to a gated scenario |
| B2 | Volcano gnome: VLGIN arrival, GNOIN departure | `77act2.mud:756` VOLGNOME, `:768` GNOME-FUNCTION, `:504` RISE-AND-SHINE | ordinary play (untie the balloon and stay on the ledge) | observed once (ungated probe, 706-line prefix) | promote the probe; add paying the gnome and the escape door |
| B3 | Balloon failure modes: BRNIN expiring in the air, crash while occupied, Volcano View | `77act2.mud:419` BALLOON, `:603` BURNUP | ordinary play | assumption | new native probes, one per outcome |
| B4 | Thief behaviour: the bag falling when a thrown knife frightens him away (the bag drop at his death is gated since baseline v3), chance appearance in another room, leaving a fight, stiletto knocked away, gifts and thrown objects, theft from the room while present | `77act1.mud:1284` ROBBER, `:1472` ROBBER-FUNCTION | random (ROBBER demon, PROB) | assumption | several boot epochs; record seeds; state checkpoints on ROBBER's bag |
| B5 | Alternative combat outcomes: hero recovers from unconsciousness, troll and thief results not on the gated routes | `78melee.mud:282` FIGHTING, `:377` BLOW, `:496` WINNING? | random | partly observed (thief knock-out then death is gated) | several boot epochs per villain; tabulate every BLOW result seen natively |
| B6 | Death branches: third death, death in a vehicle, possessions scattered (ROB-ADV, more items than RANDOM-LIST rooms), the cyclops killing the hero | `77rooms.mud:870` JIGS-UP, `77act1.mud:934` CYCLOPS | ordinary play | assumption | one native route per branch |
| B7 | River and reservoir: the falls and the barrel, the reservoir refilling | `77act2.mud:217` FALLS-ROOM, `:301` OVER-FALLS, `77act1.mud:150` RESERVOIR-SOUTH, `:164` RESERVOIR-NORTH | ordinary play | assumption | extend boat-river and dam-sluice routes |
| B8 | Optional timers: lamp counting down away from the hero, moving in the dark after burn-out, positive ASTRENGTH reset | `77act1.mud:2006` LIGHT-INT, `78melee.mud:504` CURE-CLOCK | ordinary play | assumption | extend lamp-burnout and cure-recovery |
| B9 | Gas room with a flame lit inside; machine switch without an indirect object | `77act2.mud:3` BOOM-ROOM, `:139` MSWITCH-FUNCTION | ordinary play | the second was seen in the #196 sweep only | two short routes |
| B10 | Parser edge cases beyond the gated ones (orphans, ambiguity, `again`, multiple objects, long input) | `77np.mud` | ordinary play | partly observed (three parser scenarios are gated) | a parser corpus compared line by line with native |
| B11 | The dormant 1977 DO-SAVE/DO-RESTORE (20-minute rule, WINNERS, PLAYED-TIME) | `77rooms.mud:377-444`, replaced by `77patch.mud` | not reachable in the pinned run | not observable natively | document only; it would need a separately pinned, unpatched definition and a maintainer decision |

## C. General-purpose historical MDL conformance

Epic #177; L0 is #178. The conformance runner, inventory and manual corpus
are on main since `da781ea`: 74 PASS and 14 XFAIL over 44 fixtures on two
execution paths.

| # | Item | Issues | Notes |
|---|---|---|---|
| C1 | Finish L0: classify the remaining manual transcript candidates and other identified examples; every XFAIL issue-linked | #178 | The inventory lists every manual construct with its status; most are NOT_TESTED. |
| C2 | Runtime hardening | #120, #127, #129, #126, #134 | #120 first: it is the security blocker for any exposed service. Then STRING literal identity (#127), CHTYPE to a shadowing NEWTYPE (#129), read-time `%` interning order (#126), `..A` in the reader (#134). |
| C3 | Core reader, evaluator and type semantics | #183, #184, #206 | Typed FUNCTION literals and `%%` (#183), explicit EVAL and environments (#184), control characters in PRIN1/PRINTSTRING (#206). |
| C4 | Binding, association and declaration semantics | #179, #186, #187, #185 | Open semantic decisions on PUTPROP/GETPROP (#179), GET's second evaluation (#186) and association lifetime (#187) need the manual read against Confusion and a recorded decision before code. Locatives are #185. |
| C5 | Errors and handlers | #177 | HANDLER and EVENT are stubs in pinned Confusion, so the manual is the only specification. |
| C6 | Activations and continuations | #204 | Manual §11.6 SAVE/RESTORE: RESTORE makes the suspended SAVE return "RESTORED". Not provided by the Zork adapter and not to be built from it. |
| C7 | Coroutines and interrupts | #177 | After C6; share the activation machinery. |
| C8 | Platform-dependent facilities and their documented mappings | #181, #182 | File names, channels, time, SQRT (#182); each mapping recorded as a deviation with its reason. |

Known deviations from historical MDL that remain after M4 are listed in
`docs/conformance/DEVIATIONS.md` and the ADRs: SAVE is a session record and
RESTORE a strict error outside the Zork adapter (ADR-0048); OPEN is
read-only against an allowlist (ADR-0055); REP is inert with a host loop
(ADR-0049); attached declarations are not enforced (the #196 ADR
amendment, following Confusion); the 14 XFAIL manual examples.
