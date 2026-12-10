# Runtime Allocation & Resource Safety Inventory — MDL-Racket

**Baseline:** `af4f7fa42d43afe49d9c67361f420e6c21519c67` + M7.2.2 Workstream C (`feat/m7.2.2-resource-safety`)

---

## 1. Security Boundary Statement

Single-allocation guards and logical storage accounting in MDL-Racket **do not constitute a complete OS or multi-tenant execution sandbox**. They prevent accidental or single-call host VM aborts (`Racket virtual machine has run out of memory; aborting`, Issue #120) during trusted local execution and IDE sessions. Untrusted multi-tenant execution requires OS-level isolation (containers, `ulimit` / cgroups, process-per-tenant limits).

---

## 2. Host Allocation Limits & Parameter Validation

`mdl/runtime/core.rkt` enforces validated parameters before single large host allocations:

| Parameter | Default | Guard | Meaning |
|---|---|---|---|
| `current-mdl-max-allocation-elements` | `4,194,304` | `#f` or positive exact integer | Maximum elements in a single `IVECTOR` or `IUVECTOR` allocation (~32 MiB pointer vector on 64-bit BC/CS). |
| `current-mdl-max-string-length` | `16,777,216` | `#f` or positive exact integer | Maximum characters in a single `ISTRING` or `STRING` concatenation (~64 MiB UCS-4 Racket string). |

Malformed parameter values (`0`, negative integers, floats, non-integers, strings, symbols) are rejected immediately by `check-allocation-limit` so limits cannot be accidentally disabled.

Historical MDL argument validation (`nonnegative FIX`, `STRING expects STRING or CHARACTER`) runs **before** `mdl-check-pre-allocation!`, preserving exact historical error precedence. Host safety checks run **before** initializer evaluation (`IVECTOR`/`IUVECTOR`/`ISTRING` fill expressions), so rejected requests execute zero initializer side effects.

---

## 3. Complete Allocation-Path Inventory

| Subsystem / Path | Primitives / Functions | Logical Accounting (`mdl-track-allocation!`) | Host Pre-Allocation Cap | Status & Residual Risk |
|---|---|---|---|---|
| **Sized constructors** | `IVECTOR`, `IUVECTOR`, `ISTRING` | `VECTOR`/`UVECTOR` tracked post-build; `ISTRING` untracked (Racket string) | **Protected** (`current-mdl-max-allocation-elements` / `current-mdl-max-string-length` + `> fix-max`) | Protected against single-call VM OOM across ordinary `#lang mdl`, `FLOAD`, `mdl/test`, `mdl/listener`, and `mdl/debug`. Repeated allocations below per-call caps remain cumulative. |
| **String concatenation** | `STRING` (`mdl-string`) | Untracked (Racket string) | **Protected** (`current-mdl-max-string-length` on summed piece lengths) | Protected against single-call concatenation OOM. |
| **Structure creation & copying** | `LIST`, `VECTOR`, `UVECTOR`, `SUBSTRUC` | Tracked (`2` / `2n+2` / `n+2` words) | Bounded by input argument/source length | Safe for single call; `SUBSTRUC` bounded by existing source length. |
| **User-defined initializer evaluation** | `IVECTOR`/`IUVECTOR`/`ISTRING` fill thunk | Each allocated child tracked if structured | Per-call element cap checked before loop | Initializer cannot run if length > cap; an initializer that loops/recurses internally is unbounded unless OS-limited. |
| **Reader & parser allocations** | `mdl/parser.rkt`, `mdl/lang/reader.rkt` | Not tracked in MDL logical memory | Host-side source size bounded in IDE/CLI; unbounded in raw `racket` CLI | Very large `.mdl`/`.mud` files passed directly to `racket` allocate AST nodes proportionally to file size. |
| **Runtime value rendering** | `safe-format-value/bounded` (`mdl/debug.rkt`, shared with `mdl/test.rkt`) | N/A | **Protected** (`fmt-budget`: output bytes, visited nodes, depth, per-string/atom caps) | Cycle-aware and avoids `PRINTTYPE`/`EVALTYPE`/`APPLYTYPE`; bounded intermediate allocations. |
| **Native testing & debugger serialization** | `mdl/test-protocol.rkt`, `mdl/debug-protocol.rkt` | N/A | **Protected** (`MAX-FRAME-BYTES` = 4 MiB, `MAX-REGISTERED-TESTS` = 4096, `MAX-TEST-NAME-BYTES` = 256, `MAX-ERROR-MESSAGE-BYTES` = 4096, `MAX-OUTPUT-EVENTS` = 4096) | Host-side TS client also enforces `MAX_AGGREGATE_PROTOCOL_BYTES` (8 MiB) and `MAX_AGGREGATE_OUTPUT_BYTES` (256 KiB). |
| **Listener I/O buffering** | `mdl/listener.rkt`, `mdl/listener-protocol.rkt` | N/A | **Protected** (`DEFAULT-MAX-VALUE-BYTES` = 256 KiB, `MAX-FRAME-BYTES` = 4 MiB) | `stdout`/`stderr` capture and `READSTRING` input buffers are bounded by frame/session caps. |

---

## 4. Racket BC vs CS Defaults

Both Racket 8.10 BC and Racket 8.14 / 9.3 CS represent Racket strings as 4-byte-per-character UCS-4 arrays (`16,777,216` chars ≈ `64 MiB` raw buffer) and Racket vectors as `8` bytes/slot on 64-bit (`4,194,304` elements ≈ `32 MiB`). `mdl-ivector-build` also builds an intermediate `for/list` of `size` cons cells (`~64 MiB` at `4M`) before `list->vector`, totaling `< 128 MiB` peak for a single max-size call — well within standard CI and desktop memory limits on both BC and CS.
