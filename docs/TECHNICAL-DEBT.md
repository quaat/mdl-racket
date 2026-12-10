# Upstream Technical-Debt Register & Backlogs — MDL-Racket

**Baseline revision:** `c58943d` (`main`, post-PR #244 and #245) + `feat/m7.2.2-resource-safety` (`quaat/mdl-racket#246`)
**Reconciled:** 2026-12-10 (M7.2.2 Cross-Repository Production Hardening)

This register consolidates open GitHub issues, security/resource-bound items, developer-tooling runtime debt, historical Zork release readiness (`#214`), and the dependency-ordered MDL language conformance backlog (`#177`). It does not close any open issue merely by documenting it.

---

## 1. Prioritized Technical-Debt Register

### TD-01 — Issue #120: Allocation before logical resource-limit enforcement
- **GitHub Issue:** [#120](https://github.com/quaat/mdl-racket/issues/120)
- **Exact defect or omission:** Sized constructors (`ISTRING`, `IVECTOR`, `IUVECTOR`, and `STRING` concatenation) allocate host Racket memory proportional to the requested count before `mdl-track-allocation!` runs, allowing a huge request such as `<ISTRING 34359738367>` to abort the Racket VM (`out of memory`) rather than raising a catchable MDL error.
- **Reproduction evidence:** Under `ulimit -v 1048576` on `fc09b27`, `(mdl-apply (mdl-root-atom "ISTRING") 1000000000)` exits with status `134` (`SIGABRT`, `out of memory`), bypassing `with-handlers`.
- **Affected subsystem:** `mdl/runtime/core.rkt` (`mdl-ivector-build`, `mdl-iuvector-build`, `mdl-istring-build`, `mdl-string`).
- **Severity:** High (denial-of-service / VM abort).
- **Threat model:** Untrusted or buggy MDL code inside a shared or IDE-managed runtime session requests a large constructor length to crash the host Racket process before logical storage accounting can intervene.
- **Dependencies:** None (must preserve `DIVERT-AGC` / `BLOAT` schedules and `fix-max` arithmetic).
- **Proposed correction:** Enforce `mdl-check-pre-allocation!` (checking `current-mdl-max-allocation-elements`, `current-mdl-max-string-length`, and `fix-max` logical overflow) before host allocation in all sized constructors and `mdl-string`. **Single-allocation guard merged in `quaat/mdl-racket#245` (`af4f7fa42d43afe49d9c67361f420e6c21519c67`). Parameter guards and the complete allocation-path inventory are added in `quaat/mdl-racket#246` (`docs/RESOURCE-SAFETY.md`).** Remaining scope (cumulative allocation across loops, reader/parser/listener buffers, and OS-level memory isolation) remains open under `#120`.
- **Acceptance tests:** `tests/allocation_guard_test.rkt` + bounded `ulimit -v` subprocess regression on BC and CS.
- **Target milestone:** M7.2.1 (`#245` merged) / M7.2.2 Workstream C (`#246`) / Pre-v0.1.0 security hardening.
- **Disposition:** **Single-allocation and parameter guards landed**; **Non-blocking** for single-user local Zork M4 baseline; **Remaining multi-tenant / cumulative allocation isolation** remains open under `#120` (see `docs/RESOURCE-SAFETY.md`).

### TD-02 — Issue #228: Save-store ancestor symlink race
- **GitHub Issue:** [#228](https://github.com/quaat/mdl-racket/issues/228)
- **Exact defect or omission:** `zork/` save-store directory verification and file write are not atomic against a concurrent ancestor symlink swap between check and open/write (TOCTOU).
- **Reproduction evidence:** Recorded in [#228](https://github.com/quaat/mdl-racket/issues/228) and `docs/USER-GUIDE.md` security limits.
- **Affected subsystem:** `zork/save-store.rkt` / `zork/game-command.rkt`.
- **Severity:** Medium (local filesystem race under adversarial local directory mutation).
- **Threat model:** A local attacker with write access to an ancestor directory swaps a path component for a symlink between directory validation and save-file write.
- **Dependencies:** OS-level `openat` / `O_NOFOLLOW` primitives (POSIX-specific; Windows differs).
- **Proposed correction:** Use handle-relative (`openat` / `O_NOFOLLOW` FFI or documented POSIX confinement) or document OS-level single-user boundary if Racket FFI is deferred.
- **Acceptance tests:** Adversarial symlink-swap test on POSIX save directory.
- **Target milestone:** v0.1.0 Stage A6 / post-v0.1.0 hardening.
- **Disposition:** **Non-blocking** for single-user local play with private `0700` save directory; **Blocking** for multi-tenant/shared save stores.

### TD-03 — Issue #214: Historical Zork v0.1.0 release readiness
- **GitHub Issue:** [#214](https://github.com/quaat/mdl-racket/issues/214)
- **Exact defect or omission:** Release candidate `v0.1.0-rc.1` packaging, source-root search outside clone `.cache`, Stage C usability fixes, and multi-platform (CS/macOS/Windows) qualification remain incomplete.
- **Reproduction evidence:** `docs/STATUS.md` and `docs/RELEASE-PLAN.md` (`A1`–`A8` checklist).
- **Affected subsystem:** `zork/`, `info.rkt`, `scripts/`, `docs/`.
- **Severity:** Medium (release engineering & player UX).
- **Threat model:** N/A (packaging/provenance: must exclude `.cache/upstream/` from distributed archives).
- **Dependencies:** `A1`–`A6` and `A8` (resolved).
- **Proposed correction:** Complete `A1.3`–`A1.5`, `A1.7`, `A3` usability fixes, `A4`/`A6` review, and `A5` packaging smoke tests.
- **Acceptance tests:** `make release-check`, `make test-release-usability`, `make m4-check` on target platforms.
- **Target milestone:** `v0.1.0-rc.1` (`#214`).
- **Disposition:** **Blocking** for `mdl-racket` `v0.1.0` public release; **Non-blocking** for IDE tooling integration (`mdl-vscode` M7.2.1).

### TD-04 — Issue #237: Shared reader and lexical conformance
- **GitHub Issue:** [#237](https://github.com/quaat/mdl-racket/issues/237)
- **Exact defect or omission:** Shared lexical/AST conformance probes and cross-repo reader oracle corpus alignment need ongoing synchronization as `mdl-racket` and `mdl-vscode` evolve.
- **Reproduction evidence:** `mdl-vscode` differential conformance suite (`scripts/differential.mjs`) pinned to `f17e7b9`.
- **Affected subsystem:** `mdl/parser.rkt`, `mdl/lang/reader.rkt`.
- **Severity:** Low–Medium (conformance drift risk).
- **Threat model:** Silent divergence between historical MDL reader semantics and IDE static analysis.
- **Dependencies:** `mdl-vscode` `sources.lock.json` reader-oracle governance.
- **Proposed correction:** Maintain differential probe scripts and explicit divergence records before advancing any reader-oracle pin.
- **Acceptance tests:** `make test-racket` + `mdl-vscode` `npm run test:differential`.
- **Target milestone:** Ongoing / L0–L4.
- **Disposition:** **Non-blocking** while `f17e7b9` differential suite passes with zero undocumented mismatches.

### TD-05 — Issue #177: General-purpose MDL language conformance (L0–L5)
- **GitHub Issue:** [#177](https://github.com/quaat/mdl-racket/issues/177)
- **Exact defect or omission:** Historical MDL features outside Zork's subset (e.g., `SQRT`, explicit `PUTPROP`/`GETPROP`, locatives, `EVAL` environments, typed `FUNCTION` literals, `..A`, `SAVE`/`RESTORE` continuation resumption, `PRINTSTRING` control-char escaping) remain unimplemented or divergent.
- **Reproduction evidence:** `docs/conformance/STATUS.md` and open issues `#178`–`#206`, `#126`–`#134`.
- **Affected subsystem:** `mdl/parser.rkt`, `mdl/compiler.rkt`, `mdl/runtime/core.rkt`.
- **Severity:** Medium (completeness for general-purpose MDL programs).
- **Threat model:** N/A (strict failure preserved on unsupported constructs).
- **Dependencies:** M4 acceptance preserved; Confusion reference probes for each slice.
- **Proposed correction:** Execute the dependency-ordered backlog in Section 3 below.
- **Acceptance tests:** `make test-manual` + Confusion differential probes per issue.
- **Target milestone:** L0–L5 (post-`v0.1.0`).
- **Disposition:** **Non-blocking** for Zork v0.1.0 and M7.2.1 native testing.

### TD-06 — Residual native-testing resource bounds
- **GitHub Issue:** Tracked under M7.1/M7.2.1 (`mdl/test.rkt`, `mdl/test-protocol.rkt`).
- **Exact defect or omission:** Protocol frames (`4 MiB`), test count (`4096`), name length (`256 B`), error message (`4096 B`), and output events (`4096`) are bounded, and `safe-format-value/bounded` shares a per-call budget, but intermediate Racket allocations inside user test code are not OS-sandboxed or memory-isolated beyond `current-mdl-max-allocation-elements` and `mdl-track-allocation!`.
- **Reproduction evidence:** `mdl/test-protocol.rkt` and `mdl/debug.rkt` inspection (M7.1 F-02/F-03).
- **Affected subsystem:** `mdl/test.rkt`, `mdl/test-protocol.rkt`, `mdl/debug.rkt`.
- **Severity:** Low (single-user local test execution).
- **Threat model:** Trusted local test execution; fresh-process isolation (`ADR-0029`) limits cross-test contamination.
- **Dependencies:** TD-01 (`#120`).
- **Proposed correction:** Document bounded representation limits accurately; keep fresh-process per-test isolation.
- **Acceptance tests:** `tests/test_native_testing_test.rkt`, `tests/test_native_testing_protocol_test.rkt`.
- **Target milestone:** M7.2.1 (documented) / future multi-tenant sandboxing if ever needed.
- **Disposition:** **Non-blocking**.

### TD-07 — Remaining source-attribution limitations
- **GitHub Issue:** Tracked under M7.1 F-04 / M6B.
- **Exact defect or omission:** Test failures inside macro-expanded forms, `EVAL`ed lists, or primitives without compiler-emitted `mdl-source-loc` wrappers may report registration or entry-file coordinates rather than the exact inner failing subform.
- **Reproduction evidence:** `tests/test_native_testing_protocol_test.rkt` (F-04 LF/CRLF source-attribution tests).
- **Affected subsystem:** `mdl/compiler.rkt`, `mdl/runtime/core.rkt`, `mdl/test.rkt`.
- **Severity:** Low.
- **Threat model:** N/A (diagnostic precision).
- **Dependencies:** M6B compiler source-location instrumentation.
- **Proposed correction:** Return precise coordinates only when supported by runtime `mdl-debug-frames` / `exn:fail:mdl` evidence; represent absent coordinates explicitly rather than fabricating them.
- **Acceptance tests:** `tests/test_native_testing_protocol_test.rkt`.
- **Target milestone:** M7.4 / post-M7.2.1.
- **Disposition:** **Non-blocking**.

### TD-08 — Shared debugger/testing loading and value-rendering infrastructure
- **GitHub Issue:** Tracked under M7.1 F-03 / F-05.
- **Exact defect or omission:** `mdl/test.rkt` and `mdl/debug.rkt` share `safe-format-value/bounded` and `mdl-session-eval-lang-mdl!`, but session-based `#lang mdl` loading still differs from standalone `racket file.mdl` module compilation (module-level Racket `require` forms outside the MDL reader, submodule exports).
- **Reproduction evidence:** `mdl/test.rkt` and `mdl/debug.rkt` (`M7.1` F-05).
- **Affected subsystem:** `mdl/test.rkt`, `mdl/debug.rkt`.
- **Severity:** Low.
- **Threat model:** N/A (semantic transparency).
- **Dependencies:** None.
- **Proposed correction:** Keep shared helpers synchronized and document session-based `#lang mdl` differences explicitly.
- **Acceptance tests:** `tests/test_native_testing_test.rkt` + `mdl-vscode` debugger smoke tests.
- **Target milestone:** M7.4.
- **Disposition:** **Non-blocking**.

### TD-09 — Unverified macOS hosted runtime & IDE qualification (`UNVERIFIED`)
- **GitHub Issue:** Tracked under `mdl-vscode` M7.2.2 Workstream E and `mdl-racket#214` (`A2`).
- **Exact defect or omission:** Hosted `macos-15` CI runners repeatedly failed to provision (`SYS-UNVERIFIED`), leaving macOS runtime/debugger/native-testing/IDE execution unverified on hosted infrastructure.
- **Reproduction evidence:** Cancelled/failed `macos-15` provisioning runs in `mdl-vscode` M6B/M7.2.1 CI.
- **Affected subsystem:** Hosted macOS qualification for `mdl-racket` and `mdl-vscode`.
- **Severity:** Medium (platform coverage gap; must never be reported as verified).
- **Threat model:** N/A (platform verification coverage).
- **Dependencies:** Working macOS runner or physical macOS test host.
- **Proposed correction:** Keep macOS explicitly documented as **`UNVERIFIED`** across both repositories until real macOS hosted or local runs pass without skipped checks.
- **Acceptance tests:** Full `make test` (`mdl-racket`) and `test:real-runtime` / `test:real-testing` / VS Code smoke (`mdl-vscode`) on macOS.
- **Target milestone:** Cross-platform qualification / `#214` `A2`.
- **Disposition:** **Explicitly `UNVERIFIED`**; non-blocking for Linux/Windows IDE releases when documented honestly.

---

## 2. Historical Release-Readiness Assessment (#214)

| #214 Workstream | Status | Evidence / Remaining Work |
|---|---|---|
| `A1` Installation & source acquisition | **Partially verified** | `A1.1` (`#224`) & `A1.2`/`A1.6` (`#227`) merged; `A1.3` (`--name mdl-racket`), `A1.4` (`collection 'multi` scope), `A1.5` (non-clone game-dir search), `A1.7` (`define-runtime-path` packaging exclusion) pending. |
| `A2` Racket versions & platforms (`#181`) | **Partially verified** | `#181` fixed (`#223`); Linux 8.10 BC and 9.3 CS pass `smoke`, `test-historical`, `m4-check`; CS per-prefix, DrRacket CS, Windows Zork gameplay, and macOS remain `UNVERIFIED` / `NOT RUN`. |
| `A3` CLI & DrRacket usability (`#218`) | **Partially verified** | `#218` printing fixed; launcher preflight/hints (`#229`) merged; `make test-release-usability` automated; DrRacket manual check and `--game-save-dir` UX fixes pending. |
| `A4` Persistence documentation | **Implemented (review pending)** | `docs/USER-GUIDE.md` (`#233`) merged; final user-walkthrough verification pending. |
| `A5` Packaging & smoke test | **Partially verified** | `make release-smoke-install` / `release-smoke-persistence` pass on 8.10 BC and 9.3 CS (`#232`); Stage F archive allowlist & license checks pending. |
| `A6` Security & operational limits | **Partially verified** | Documented in `docs/USER-GUIDE.md` and `docs/RESOURCE-SAFETY.md`; `#120` single-allocation (`#245`) and parameter (`#246`) guards landed; cumulative allocation & `#228` remain open. |
| `A8` Persistence robustness (`#216`) | **PASS (for slice)** | Merged (`#226`, `623391d`); recoverable save failures preserve session. |
| `A7` Release candidate `v0.1.0-rc.1` | **BLOCKED** | Blocked on remaining `A1.3`–`A1.5`, `A1.7`, `A3`, `A5`, `#228`, and platform verification; preserves existing M4 accepted baseline intact. |

---

## 3. Ordered General MDL Language-Conformance Backlog (#177)

Ordered by dependency rather than convenience for developer tooling:

1. **Tier 0 — Inventory & Reader Foundation (`L0` / Reader)**
   - `#178` L0 conformance inventory & remaining manual example classification (blocks accurate L1–L5 tracking).
   - `#134` Reader: `..A` (`<LVAL <LVAL A>>`) support vs strict error (reader-level).
   - `#126` Read-time `%` evaluation ordering vs enclosing form atom interning (reader/atom-space contract).
2. **Tier 1 — Core Identity, Math, & Property Associations (`L1`)**
   - `#179` Explicit `PUTPROP` / `GETPROP` associations (preflight recorded; awaiting maintainer decision on removal result).
   - `#186` `GET` association-miss fallback second evaluation (depends on `#179` association semantics).
   - `#187` Association lifetime, reclamation, and locative reachability (depends on `#179`, `#185`).
   - `#182` `SQRT` numeric primitive (standalone L1 math).
   - `#127` `STRING` literal identity & mutability parity with Confusion.
   - `#129` `CHTYPE` to `NEWTYPE` named like a builtin on another `OBLIST`.
3. **Tier 2 — Evaluation, Environments, & Printing (`L2`–`L3`)**
   - `#184` Explicit `EVAL` and first-class environments.
   - `#206` `PRINTSTRING` / `PRIN1` control-character escaping parity (`^X`).
4. **Tier 3 — Reader Literals, Locatives, & Control Continuations (`L4`–`L5`)**
   - `#183` Typed `FUNCTION` literals and `%%` double-percent macros.
   - `#185` Locatives (`LLOC`, `GLOC`, `AT`, `SETLOC`, `IN`).
   - `#204` `SAVE`/`RESTORE` resuming the suspended `SAVE` activation (manual §11.6).
