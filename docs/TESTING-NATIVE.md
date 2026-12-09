# Native MDL Testing Runtime (`mdl/test`, `mdl/test-protocol`)

> Status: M7.1 Production Native Testing Runtime (`feat/m7.1-native-testing`)

## 1. Overview

`mdl/test.rkt` and `mdl/test-protocol.rkt` provide a session-scoped, process-isolated native testing runtime for MDL-Racket. Testing primitives are **only** installed inside explicitly created `make-mdl-test-session` environments and are never exposed in ordinary `#lang mdl` module execution, historical `FLOAD` sessions, interactive listener sessions, or Zork gameplay.

## 2. Registration & Assertion API

Tests are ordinary compiled zero-argument MDL functions (`SUBR` / `FUNCTION`):

```lisp
<DEFINE TEST-ADDITION ()
    <TEST-ASSERT-EQ 5 <+ 2 3>>>

<TEST-REGISTER "addition" ,TEST-ADDITION>
```

### Primitives (Testing Session Only)

- `<TEST-REGISTER name callable-or-atom>`:
  - `name` must be a non-empty MDL `STRING`.
  - `callable-or-atom` may be a zero-argument callable (`FUNCTION` / `SUBR` with 0 required args, or Racket procedure) or an `ATOM` whose global value (`GVAL`) is such a callable.
  - Registration does **not** execute the test body.
  - Rejects duplicate test names and functions requiring `>= 1` arguments.
- `<TEST-ASSERT expr [message]>`:
  - Passes when `expr` is truthy (`#FALSE ()` is the sole falsy value in MDL; `0`, `""`, and `()` are truthy).
  - Raises a structured `exn:fail:mdl-test-assertion` on failure.
- `<TEST-ASSERT-EQ expected actual [message]>`:
  - Compares values using historical `mdl-equal?` structural equality.
  - Contains cyclic-structure equality errors as structured test failures rather than crashing the runner.
  - Renders `expected` and `actual` using side-effect-free `safe-format-value/bounded` (`MAX-INSPECT-DEPTH = 16`, bounded length).
- `<TEST-SKIP [reason]>`:
  - Raises `exn:mdl-test-skip` so the runner records status `"skipped"`.

## 3. Execution Modes & Project Root Containment

`mdl-test-load-file!` requires an explicit `root-dir` and verifies that `entry-file` resolves canonically inside `root-dir` (preventing path-traversal escapes).

Two modes are supported (auto-detected from `#lang mdl` header or explicit `mode`):

- **`lang-mdl`**: Strips the `#lang mdl` first line (`strip-lang-mdl-first-line`) and compiles/evaluates forms in the test session with preserved 1-based line and column source locations (LF and CRLF).
- **`fload-loader`**: Loads historical non-`#lang mdl` MDL files using `mdl-session-load!` with `current-directory` and `FLOAD` resolution rooted at `root-dir`.

## 4. Fresh-Process Isolation Contract

Each selected test execution runs in a fresh `racket -S <repo> -l mdl/test-protocol` subprocess with fresh:
- Global bindings (`GVAL`), dynamic local bindings (`LVAL`), `ATOM` / `OBLIST` tables, reader configuration, and channels.

**Limitation**: Fresh-process isolation prevents in-memory state leakage across tests, but does **not** sandbox external filesystem, network, or subprocess side effects performed by user code. Test suites should follow a registration-only top-level convention.

## 5. Stdio Framing Protocol (`1.0`)

`mdl/test-protocol.rkt` communicates over stdin/stdout using `Content-Length: <bytes>\r\n\r\n<utf8-json>` frames:

- Limits: `MAX-HEADER-BYTES = 16384`, `MAX-REQUEST-BYTES = 1048576`, `MAX-FRAME-BYTES = 4194304`, `MAX-OUTPUT-BYTES = 262144`.
- Rejects missing/duplicate `Content-Length`, oversized headers/frames, malformed JSON, and unexpected EOF with structured `error` frames and exit code `1`.
- Operations:
  - `listTests`: loads `entryFile` within `rootDir`, emits `testInventory` with ordered `{name, registrationIndex, source}` records without executing test bodies.
  - `runTest`: loads `entryFile`, emits `testStarted` immediately before invoking `testName`, streams bounded UTF-8-safe `output` events (preventing output-spoofing of protocol frames), and emits `testResult` with `status` (`passed`, `failed`, `skipped`, `mdl-error`, `host-error`, `quit`, `cancelled`, `missing`, `load-error`), `initDurationMs`, `durationMs`, and `outputTruncated`.

## 6. Release-Qualification Impact

`mdl/test.rkt` and `mdl/test-protocol.rkt` are additive modules. `mdl/compiler.rkt` only records required-argument counts via `mdl-register-min-arity!` without changing compiled execution, and `mdl/capabilities.rkt` advertises `testSupported: #t` and `testProtocolVersions: ["1.0"]`. Historical Zork parity and `v0.1.0` qualification semantics are unaffected.
