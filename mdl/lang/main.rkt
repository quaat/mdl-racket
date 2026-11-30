#lang racket/base
;; Module language of `#lang mdl`: the bindings the compiled MDL program uses.
;;
;; Module evaluation (issue #218, ADR-0067, docs/SEMANTICS.md "#lang mdl
;; module evaluation"). As in a FLOADed file, a `#lang mdl` module's forms are
;; evaluated in order and the value of a top-level form is not printed (the
;; analogy is about printing only: an error propagates out of the module
;; rather than entering a nested ERROR listener as in Confusion). Only explicit MDL output (PRINC, PRIN1, PRINT, CRLF, ...) writes.
;; Hence the module body is the kernel's non-printing `#%plain-module-begin`
;; rather than racket/base's printing `#%module-begin`, which would print each
;; value with Racket's printer and add a `configure-runtime` submodule that
;; sets up Racket's printer for a Racket REPL. Nothing else about expansion
;; changes: forms, evaluation order, side effects, definitions and error
;; propagation are those of the compiled program.
;;
;; There is no MDL listener yet. A future one must print with MDL's PRIN1, as
;; LISTEN does; until then an interaction in a module's namespace (DrRacket's
;; interactions window, `enter!`) is refused rather than evaluated as Racket
;; and printed with Racket's printer.
(require racket/base "../runtime/core.rkt"
         (for-syntax racket/base))
(provide (except-out (all-from-out racket/base) #%module-begin #%top-interaction)
         (rename-out [#%plain-module-begin #%module-begin]
                     [mdl-top-interaction #%top-interaction])
         (all-from-out "../runtime/core.rkt"))

(define-syntax (mdl-top-interaction stx)
  (raise-syntax-error
   'mdl
   (string-append
    "interactive MDL evaluation is not supported: there is no MDL listener (#218).\n"
    "In DrRacket, edit the definitions and click Run. At a Racket REPL, leave with\n"
    ",top (xrepl) or end the input (EOF)")
   stx))
