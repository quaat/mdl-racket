# M7.1 Independent Adversarial Review (`feat/m7.1-native-testing`)

## Review Metadata

- **Branch**: `feat/m7.1-native-testing` (worktree `/home/thomas/project/quaat/.worktrees/mdl-racket-m71`, base `450f2ab5e72d3489e0b27ecdb3cddc183b02a7ee`)
- **Reviewer**: `M7.1 Independent Reviewer` (read-only `research` subagent; `codex exec` unavailable due to `codex_login::auth::manager: Failed to refresh token`)
- **Scope**: `mdl/test.rkt`, `mdl/test-protocol.rkt`, `mdl/capabilities.rkt`, `mdl/runtime/core.rkt`, `mdl/compiler.rkt`, `mdl/debug.rkt`, `tests/test_native_testing_test.rkt`, `tests/test_native_testing_protocol_test.rkt`, `docs/TESTING-NATIVE.md`

## Findings & Dispositions

| ID | Severity | Location | Summary | Disposition |
| --- | --- | --- | --- | --- |
| F1 | High | `mdl/test-protocol.rkt:216-227` | `make-mdl-test-session` called outside `with-handlers` crashes uncaught if `rootDir` is missing or not a directory | **Fixed & Verified**: moved `make-mdl-test-session` inside `with-handlers` returning structured `LOAD_ERROR` / `load-error`; added regression test 7 in `tests/test_native_testing_protocol_test.rkt` |
| F2 | Medium | `mdl/test.rkt:61` | Interpreted `mdl-function` required-argument arity was not checked at `TEST-REGISTER` time | **Fixed & Verified**: exported `mdl-function-formals` and `runtime-formal-specs` from `mdl/runtime/core.rkt` and rejected `'required`/`'quoted` formals in `resolve-callable`; added regression test 6 in `tests/test_native_testing_test.rkt` |
| F3 | Medium | `docs/TESTING-NATIVE.md:24,27,29,44` | 4 factual mismatches (`FIX`, `TEST-ASSERT` arity, `exn:mdl-test-failure`, `mdl-eval-file`) | **Fixed & Verified**: corrected all 4 references to match `mdl/test.rkt` |
| F4 | Low | `mdl/debug.rkt:234-242` | `bound-string/status` could exceed `max-bytes` by up to 3 bytes for `"..."` | **Fixed & Verified**: budgeted `(- max-bytes 3)` for truncated prefix and tightened assertion in `tests/test_native_testing_test.rkt:188` to `<= 64` |
| F5 | Low | `mdl/test-protocol.rkt` & `mdl/test.rkt` | Dropped `line`/`column` in `LOAD_ERROR`/`testResult`, unsynchronized `total-bytes-box` across stdout/stderr, unused `session` param in `resolve-callable` | **Fixed & Verified**: forwarded optional `line`/`column`, added `state-sema` in `make-bounded-output-port`, removed unused `session` param |

## 10-Criterion Assessment (Post-Remediation)

1. **Session isolation**: **PASS** — testing primitives installed only in `make-mdl-test-session`; verified absent from ordinary `FLOAD`, `#lang mdl`, and listener sessions.
2. **No global evaluator/reader/compiler semantic changes**: **PASS** — `mdl/compiler.rkt` only registers arity in weak hash via `mdl-register-min-arity!`.
3. **Function-based registration API correctness**: **PASS** — both compiled (`procedure?`) and interpreted (`mdl-function?`) zero-arg checks enforced at `TEST-REGISTER` time.
4. **Error & failure containment**: **PASS** — `passed`, `failed`, `skipped`, `mdl-error`, `host-error`, `quit`, `cancelled`, `missing`, `load-error`, cyclic `mdl-equal?`, and historical `UNWIND` behavior verified.
5. **Bounded value rendering**: **PASS** — `safe-format-value/bounded` enforces `MAX-INSPECT-DEPTH = 16`, cycle tracking, and strict `max-bytes` cap.
6. **Loading & project-root containment**: **PASS** — canonical `path-within-root?` blocks escapes, missing `rootDir` returns structured `LOAD_ERROR`/`load-error`, and LF/CRLF line/col preservation verified.
7. **Stdio protocol robustness**: **PASS** — `Content-Length` limits, incremental UTF-8 splitting, semaphore-protected byte budget, output-spoofing containment, and `testStarted` ordering verified.
8. **Fresh-process isolation & resource cleanup**: **PASS** — fresh process per test execution verified.
9. **Capability & documentation accuracy**: **PASS** — `mdl/capabilities.rkt` and `docs/TESTING-NATIVE.md` match implementation.
10. **Release-qualification preservation**: **PASS** — additive modules leave `v0.1.0` / `m4-accepted` semantics intact.

## F-01–F-06 Hardening Review

- **Reviewer**: `M7.1 Hardening Reviewer` (read-only `research` subagent)
- **Scope**: F-01 (`fload-loader` PASS/QUIT/PARTIAL/FAIL), F-02 (incremental header bounds, EOF header detection, strict UTF-8, outbound `MAX-FRAME-BYTES`, `MAX-REGISTERED-TESTS`, `MAX-TEST-NAME-BYTES`, `MAX-ERROR-MESSAGE-BYTES`, `MAX-OUTPUT-EVENTS`, O(1) registry), F-03 (shared byte/node/depth budget in `safe-format-value/bounded`), F-04 (source attribution & LF/CRLF coordinates), F-05 (shared `mdl-session-eval-lang-mdl!` & root-relative paths), F-06 (`mdl-false?` payload FALSE).
- **Findings & Dispositions (0 Critical, 0 High, 1 Medium, 2 Low)**:
  1. **[Medium]** `mdl/test.rkt` (`TEST-ASSERT-EQ` comparison error, `missing`, and `mdl-error`/`host-error` messages) omitted `bound-msg`: **Fixed & Verified** (wrapped all three with `bound-msg`).
  2. **[Low]** `write-frame!` raised `exn:fail?` uncaught on outbound `FRAME_TOO_LARGE`: **Fixed & Verified** (dedicated `exn:mdl-protocol-frame-too-large` caught at top level of `run-test-protocol!` returning exit code `1`).
  3. **[Low]** `docs/TESTING-NATIVE.md` `source` vs `source.file` wording: **Fixed & Verified** (clarified `source` string vs `source.file` object).
