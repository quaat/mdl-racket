# #218: `#lang mdl` modules do not print top-level results

Development record for issue #218 (conformance track #177), branch
`feat/218-lang-mdl-printing` on `main` `b9655bf`. Decision: ADR-0067
(proposed). Contract: `docs/SEMANTICS.md`, "`#lang mdl` module evaluation".

Gate label for this slice: **implementation and reference probe PASS;
DrRacket GUI check NOT RUN** (see "Unresolved").

## Provenance

| Item | Value |
|---|---|
| Base commit | `b9655bf` (`main`, Merge PR #220) |
| Upstream `mdlzork` (sources.lock.json) | `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3` |
| Upstream `mit_zork` (sources.lock.json) | `d94501340842e006791fce0757dc0043b8ec8916` |
| Reference interpreter | `.cache/build/confusion_patched/mdli`, sha256 `6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789` (not rebuilt) |
| MDL manual | `taradinoc/mdl-docs@89707367b951ea79bedc71f51ab213886e0f62ce` (§2.1, §11.7.1–11.7.2, §16.1) |
| Racket | `Welcome to Racket v7.9 [bc].` |
| Python (conformance) | 3.13.0 (repository `.venv`; see "Sandbox notes") |

## Manual

- §2.1: input goes through `READ`, `EVAL`, `PRINT`; "Actually, the sequence
  is more like `READ`, `CRLF`, `EVAL`, `PRIN1`, `CRLF`".
- §16.1 `LISTEN`: "drops into an infinite READ-EVAL-PRINT loop".
- §11.7.1 `LOAD`: "`READ`s and `EVAL`s every MDL object in the file";
  §11.7.2 `FLOAD` "acts just like `LOAD`". Neither prints values.

## Native reference probe

Command (from the worktree root; runs only in a fresh `mktemp -d` under
`$TMPDIR`, never in `.cache/upstream`):

```
bash docs/evidence/releases/v0.1.0/dev/218-probe.sh \
  <repo>/.cache/build/confusion_patched/mdli
```

Exit status 0. Probe file `probe.mud` (identical in both cases):

```
<+ 1 2>
<SETG X 5>
"str"
<PRINC "hi">
<DEFINE F (A) <+ .A 1>>
<F 4>
(1 2 3)
```

Output (verbatim, `TZ=UTC`, default RNG, no other input):

```
interpreter: <repo>/.cache/build/confusion_patched/mdli
sha256: 6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789
== case fload: exit=0
-- stdin:
<FLOAD "probe.mud">
<QUIT>
-- stdout after the LISTENING-AT-LEVEL banner (od -c):
0000000   L   I   S   T   E   N   I   N   G   -   A   T   -   L   E   V
0000020   E   L       1       P   R   O   C   E   S   S       1  \n   h
0000040   i   "   D   O   N   E   "  \n
0000050
-- stderr:
== case listen: exit=0
-- stdin:
<+ 1 2>
<SETG X 5>
"str"
<PRINC "hi">
<DEFINE F (A) <+ .A 1>>
<F 4>
(1 2 3)
<QUIT>
-- stdout after the LISTENING-AT-LEVEL banner (od -c):
0000000   L   I   S   T   E   N   I   N   G   -   A   T   -   L   E   V
0000020   E   L       1       P   R   O   C   E   S   S       1  \n   3
0000040  \n   5  \n   "   s   t   r   "  \n   h   i   "   h   i   "  \n
0000060   F  \n   5  \n   (   1       2       3   )  \n
0000074
-- stderr:
```

Reading:

- (a) **FLOAD** prints only the explicit output `hi`, followed by the
  listener's own PRIN1 of FLOAD's value `"DONE"` and a newline. None of the
  file's values (`3`, `5`, `"str"`, `"hi"`, `F`, `5`, `(1 2 3)`) is printed.
- (b) **The listener** prints every value with MDL's printer (PRIN1, then a
  newline; no leading CRLF in this stdin-driven Confusion): `3`, `5`,
  `"str"`, `hi"hi"` (PRINC's output, then the value), `F` (DEFINE returns
  the atom), `5`, `(1 2 3)`.

A `#lang mdl` module therefore matches (a). What `main` `b9655bf` printed
for the same kind of file is Racket's printer, which matches neither:

```
#<procedure>  5  (mcons 1 (mcons 2 (mcons 3 '())))  "str"  3  hi"hi"  #<atom-value> ...
```

## Implementation

`mdl/lang/main.rkt` provides racket/base's `#%plain-module-begin` as the
language's `#%module-begin`, and a `#%top-interaction` that raises a syntax
error ("interactive MDL evaluation is not supported (no MDL listener; issue
#218)"). Reader, compiler and runtime are unchanged. Racket's printing
`#%module-begin` differs from the plain one in exactly two ways
(`collects/racket/private/modbeg.rkt`, `pre-base.rkt`, Racket 7.9): it wraps
each module-level expression as `(call-with-values (lambda () e)
print-values)` and adds a `configure-runtime` submodule whose only effect is
`(print-as-expression #t)`. Both are removed; expansion, evaluation order,
side effects, definitions, error propagation and (absent) source locations of
the compiled forms are otherwise identical.

Manual checks after the change (worktree root, `PLTCOLLECTS=":$PWD"`):

| Command | Exit | Output |
|---|---|---|
| `racket tests/fixtures/lang-printing.mdl \| od -c` | 0 | `h i " q " \n 5 ␠ \n` |
| `raco test tests/fixtures/lang-printing.mdl` | 0 | `hi"q"` / `5 ` |
| `racket -l racket/base -e '(require (file "tests/fixtures/lang-printing.mdl"))'` | 0 | `hi"q"\n5 \n` |
| `racket tests/fixtures/lang-error.mdl` | 1 | stdout `before`; stderr `mdl-add: expected MDL FIX or FLOAT` with the same context lines as on `main` |
| `(module-declared? '(submod <fixture> configure-runtime) #f)` after `dynamic-require` | 0 | `#f` |

## Tests: red on `main`, green after

New: `tests/lang_module_printing_test.rkt` (6 test cases, added to
`scripts/test_racket.sh`), fixtures `tests/fixtures/lang-printing.mdl` and
`tests/fixtures/lang-error.mdl`.

Red (the final test files run against `main`'s `mdl/lang/main.rkt`):
`raco test tests/lang_module_printing_test.rkt tests/channel_port_test.rkt
tests/channel_root_identity_test.rkt` exit 1, `7/27 test failures`:

```
a #lang mdl module prints only its explicit MDL output
  actual: "#<procedure>\n5\n(mcons 1 (mcons 2 (mcons 3 '())))\n(mcons 4 (mcons 5 (mcons 6 '())))\n\"str\"\n3\n5\n\"hi\"\n\"q\"\n5\n#<atom-value>\n42\n"  expected: ""
an error in a top-level form propagates; order is preserved
  actual: "1\n\"before\"\n"  expected: ""
the module has no Racket runtime configuration or Racket REPL
  check-false params: '(#t)            (configure-runtime submodule present)
racket file.mdl writes exactly the explicit output
  actual: "#<procedure>\n5\n(mcons 1 ...)\n...\nhi\"hi\"\n\"q\"\"q\"\n\n5 5\n\n#<atom-value>\n42\n"  expected: "hi\"q\"\n5 \n"
racket file.mdl reports a top-level error and exits non-zero
  actual: "1\nbefore\"before\"\n"  expected: "before"
channel_port_test: Initial INCHAN/OUTCHAN bindings are visible to GDECL and MANIFEST.
  actual: "#<atom-value>\n#<atom-value>\ng1\n"  expected: "g"
channel_root_identity_test: (b) standalone #lang mdl module prints through its context port
  actual: "6\n"  expected: ""
```

The second test case in the file ("definitions and globals are visible after module
instantiation") passes on `main` too: it guards behaviour that must not
change.

Green: the same command exits 0 after the change; see the gate table below.

## Changed existing assertions (no assertion removed or weakened)

| Test | Before | After | Why the check is preserved |
|---|---|---|---|
| `tests/channel_port_test.rkt` (GDECL/MANIFEST case) | `(check-regexp-match #rx"\ng1\n$" output)`: PRINTSTRING's `g` followed by Racket's printing of the SETG values | `(check-equal? output "g")` | The values Racket printed (T, then 1) are already asserted through `R1-GD-ASSIGNED` and `R1-GD-RESULT`; the output check is now exact instead of a suffix match. |
| `tests/channel_root_identity_test.rkt` (b) | `(check-equal? stray "6\n")`: Racket's printing of `<SETG R1-B-RESULT <PRINTSTRING "from-b">>` on the host port | `(check-equal? stray "")` and `R1-B-RESULT` = 6 read from the module's context | The value 6 is asserted directly; host-port isolation is now total. |
| `tests/conformance/manual_test.rkt` (`lang` path) | `[current-print void]` hid Racket's module printer | override removed | The `lang` path now observes the real `#lang mdl` behaviour, so every manifest `lang` expectation checks that no result is printed. Manifest expectations are unchanged: they never contained printed results. |

The harness change is itself red on `main`: `make test-manual` with the new
`manual_test.rkt` and `main`'s `mdl/lang/main.rkt` exits 2 with 39 `lang`
FAILs, e.g. `fix-literal [lang]` output `"1\n0\n"` instead of `""`.

## Gate commands

All from the worktree root with `PLTCOLLECTS=":$PWD"`.

| Command | Where | Exit | Result |
|---|---|---|---|
| `bash scripts/test_racket.sh` | sandbox | 1 | `2/5589 test failures`: only `tests/loader_test.rkt` and `tests/percent_read_test.rkt`, `make-directory: ... /tmp/... Read-only file system` (known: they hardcode `/tmp`) |
| `bash scripts/test_racket.sh` | outside sandbox, `TMPDIR` set | 0 | `5690 tests passed` |
| `PYTHONPATH=.sandbox-pydeps/lib /usr/bin/python3 -m pytest -q tests/test_harness.py tests/conformance` | sandbox | 2 | collection error: Python 3.9 cannot parse `match` in `scripts/conformance_evidence.py` (not a test result) |
| `.venv/bin/python -m pytest -q tests/test_harness.py tests/conformance` | outside sandbox (Python 3.13) | 0 | `43 passed` |
| `make PYTHON=.venv/bin/python test-manual` on `main` runtime (baseline) | outside sandbox | 0 | `{'PASS': 74, 'XFAIL': 14}` |
| `make PYTHON=.venv/bin/python test-manual` after the change | outside sandbox | 0 | `{'PASS': 74, 'XFAIL': 14}`; per-case status lines identical to the baseline |

`make m4-check` and the per-prefix gates were not run in this slice (run by
the orchestrator).

## Sandbox notes

The per-command sandbox hides `~/.local/bin/python3.13` (target of the
repository `.venv`), and system Python 3.9 cannot import
`scripts/conformance_evidence.py`; `make test-manual` and the conformance
pytest therefore ran outside the sandbox. Two smoke tests write to a literal
`/tmp` and need the same.

## Security and licensing

No new capability: the change removes host-printer output and refuses
interactive evaluation in a `#lang mdl` module namespace; it exposes no
evaluator. No Confusion source was read or copied; the probe only executes
the pinned binary.

## Unresolved

- DrRacket (GUI) not run here. Expected: Run prints only explicit output;
  typing in the interactions window gives the "interactive MDL evaluation is
  not supported" syntax error (previously Racket evaluation with Racket's
  printer). `docs/evidence/M4/DRRACKET-MANUAL-CHECK.md` records that
  `#lang mdl` modules "Work" in DrRacket; that check needs a maintainer re-run.
- An MDL listener (LISTEN semantics with PRIN1, reading MDL syntax) remains
  unimplemented by decision.
