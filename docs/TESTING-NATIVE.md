# Native MDL Testing Runtime (`mdl/test`, `mdl/test-protocol`)

> Status: M7.1 Production Native Testing Runtime (`feat/m7.1-native-testing`)

## 1. Overview

`mdl/test.rkt` and `mdl/test-protocol.rkt` provide a session-scoped, process-isolated native testing runtime for MDL-Racket. Testing primitives are **only** installed inside explicitly created `make-mdl-test-session` environments and are never exposed in ordinary `#lang mdl` module execution, historical `FLOAD` sessions, interactive listener sessions, or Zork gameplay.

## 2. Registration & Assertion API

Tests are ordinary compiled or interpreted zero-argument MDL functions (`FUNCTION` / `SUBR`):

```lisp
<DEFINE TEST-ADDITION ()
    <TEST-ASSERT-EQ 5 <+ 2 3>>>

<TEST-REGISTER "addition" ,TEST-ADDITION>
```

### Primitives (Testing Session Only)

- `<TEST-REGISTER name callable-or-atom>`:
  - `name` must be a non-empty MDL `STRING` (up to `MAX-TEST-NAME-BYTES = 256`).
  - `callable-or-atom` may be a zero-argument callable (`FUNCTION` / `SUBR` with 0 required args, or Racket procedure) or an `ATOM` whose global value (`GVAL`) is such a callable.
  - Registration does **not** execute the test body.
  - Rejects duplicate test names, functions requiring `>= 1` arguments, and registrations beyond `MAX-REGISTERED-TESTS = 4096`.
- `<TEST-ASSERT expr [message]>`:
  - Passes when `expr` satisfies native `mdl-truthy?` (that is, any value other than `#FALSE (...)`, which in MDL includes both empty `#FALSE ()` and `FALSE` values carrying payloads such as `#FALSE ("reason")`).
  - Raises `exn:fail:mdl-test-assertion` with bounded messages (`MAX-ERROR-MESSAGE-BYTES = 4096`) on failure.
- `<TEST-ASSERT-EQ expected actual [message]>`:
  - Compares values using historical `mdl-equal?` structural equality.
  - Contains cyclic-structure equality errors as structured test failures rather than crashing the runner.
  - Renders `expected` and `actual` using side-effect-free `safe-format-value/bounded` (`MAX-INSPECT-DEPTH = 16`, `MAX-INSPECT-NODES = 128`, `MAX-ASSERT-VALUE-BYTES = 4096`, strict byte/node/depth budgets without invoking `PRINTTYPE`/`EVALTYPE`/`APPLYTYPE`).
- `<TEST-SKIP [reason]>`:
  - Raises `exn:fail:mdl-test-skip` so the runner records status `"skipped"`.

## 3. Execution Modes, Root-Relative Paths & Module Differences

`mdl-test-load-file!` requires an explicit `root-dir`. Relative `entry-file` paths are resolved **explicitly against `root-dir`** (never against the host process working directory) and must resolve canonically inside `root-dir` (preventing path-traversal escapes).

Two modes are supported (auto-detected from `#lang mdl` header or explicit `mode`):

- **`lang-mdl`**: Uses `mdl-session-eval-lang-mdl!` (shared with `mdl/debug.rkt`), stripping the `#lang mdl` first line (`strip-lang-mdl-first-line`) and compiling/evaluating forms inside the test session with preserved 1-based line and column source locations (LF and CRLF). Note: session-based `lang-mdl` evaluation shares the test session's `OBLIST`/global bindings and installs session-scoped testing primitives, rather than instantiating an isolated Racket module namespace.
- **`fload-loader`**: Loads historical non-`#lang mdl` MDL files using `mdl-session-load!` with `current-directory` and `FLOAD` resolution rooted at `root-dir`. Only `"PASS"` establishes successful initialization; `"QUIT"` maps to `"quit"`, and `"PARTIAL"` / `"FAIL"` map to `"load-error"`.

## 4. Source Attribution Contract

- **Entry-file location**: Always populated with the canonical entry file path (`source` string in `testInventory`, `testStarted`, and `LOAD_ERROR`; `source.file` in `testResult`).
- **Reader/load error coordinates (`source.line`, `source.column`)**: Populated with exact 1-based line and column when `exn:fail:mdl-reader?` supplies them (preserved across both LF and CRLF `#lang mdl` files).
- **Registration / function-definition / runtime-failure coordinates**: Not fabricated when unavailable; omitted from `source` unless supported by runtime evidence.

## 5. Fresh-Process Isolation Contract

Each selected test execution runs in a fresh `racket -S <repo> -l mdl/test-protocol` subprocess with fresh:
- Global bindings (`GVAL`), dynamic local bindings (`LVAL`), `ATOM` / `OBLIST` tables, reader configuration, and channels.

**Limitation**: Fresh-process isolation prevents in-memory state leakage across tests, but does **not** sandbox external filesystem, network, or subprocess side effects performed by user code. Test suites should follow a registration-only top-level convention.

### Residual Limitations (Rendering & Protocol Bounds)

- Bounded result representations (`safe-format-value/bounded`, `MAX-ERROR-MESSAGE-BYTES`, `MAX-OUTPUT-BYTES`) prevent unbounded serialized frames, but are **not** complete OS/memory isolation: deeply nested or large intermediate values constructed by user MDL code before assertion/printing still consume guest heap/stack until the process finishes or is terminated.
- `mdl/test-protocol.rkt` enforces per-frame (`MAX-FRAME-BYTES`, `MAX-REQUEST-BYTES`, `MAX-HEADER-BYTES`) and per-run output (`MAX-OUTPUT-BYTES`, `MAX-OUTPUT-EVENTS`) limits; host orchestrators must enforce aggregate multi-test/suite budgets and wall-clock timeouts.

## 6. Stdio Framing Protocol (`1.0`)

`mdl/test-protocol.rkt` communicates over stdin/stdout using `Content-Length: <bytes>\r\n\r\n<utf8-json>` frames:

- Limits: `MAX-HEADER-BYTES = 16384` (enforced incrementally while reading), `MAX-REQUEST-BYTES = 1048576`, `MAX-FRAME-BYTES = 4194304` (enforced on both inbound and outbound frames), `MAX-OUTPUT-BYTES = 262144`, `MAX-OUTPUT-EVENTS = 4096`.
- Rejects missing/duplicate `Content-Length`, oversized/unterminated headers, incomplete headers or bodies at EOF, invalid UTF-8 payloads, malformed JSON, and oversized outbound frames with structured `error` frames and exit code `1`.
- Operations:
  - `listTests`: loads `entryFile` within `rootDir`, emits `testInventory` with ordered `{name, registrationIndex, source}` records without executing test bodies.
  - `runTest`: loads `entryFile`, emits `testStarted` immediately before invoking `testName`, streams bounded UTF-8-safe `output` events (preventing output-spoofing of protocol frames), and emits `testResult` with `status` (`passed`, `failed`, `skipped`, `mdl-error`, `host-error`, `quit`, `cancelled`, `missing`, `load-error`), `initDurationMs`, `durationMs`, and `outputTruncated`.

## 7. Release-Qualification Impact

`mdl/test.rkt` and `mdl/test-protocol.rkt` are additive modules. `mdl/compiler.rkt` only records required-argument counts via `mdl-register-min-arity!` without changing compiled execution, and `mdl/capabilities.rkt` advertises `testSupported: #t` and `testProtocolVersions: ["1.0"]`. Historical Zork parity and `v0.1.0` qualification semantics are unaffected.
