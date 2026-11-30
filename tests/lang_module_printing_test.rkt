#lang racket/base
;; Issue #218 / ADR-0067: a `#lang mdl` module evaluates like a FLOADed file.
;; It does not print the value of any top-level form (no Racket printer, no
;; MDL printer); explicit MDL output (PRINC, PRIN1, PRINT, CRLF) is unchanged;
;; definitions are visible after instantiation; an error in a top-level form
;; propagates; the module does not offer a Racket REPL in MDL's place.
;; Contract: docs/SEMANTICS.md "#lang mdl module evaluation (#218)".
;; Reference: docs/evidence/releases/v0.1.0/dev/218-LANG-MDL-PRINTING.md
;; (pinned Confusion: FLOAD prints only explicit output; LISTEN prints values).
(require rackunit racket/runtime-path racket/port racket/system compiler/find-exe
         "../mdl/runtime/core.rkt")

(define-runtime-path printing-fixture "fixtures/lang-printing.mdl")
(define-runtime-path error-fixture "fixtures/lang-error.mdl")
(define-runtime-path core-module "../mdl/runtime/core.rkt")
(define-runtime-path project-root "..")
(define-namespace-anchor anchor)
(define test-namespace (namespace-anchor->namespace anchor))

;; The exact explicit output of lang-printing.mdl: PRINC "hi", PRIN1 "q",
;; PRINT 5 (newline, PRIN1, space), CRLF. Nothing else.
(define explicit-output "hi\"q\"\n5 \n")

;; A fresh namespace (so a fixture instantiates again) sharing this runtime
;; instance, and a fresh MDL context whose OUTCHAN writes to MDL-OUT. Anything
;; written to the host current-output-port (where Racket's module-level
;; printer writes) is captured separately as STRAY. Returns
;; (values exn-or-#f mdl-output stray-output context namespace).
(define (instantiate fixture)
  (define ns (make-base-namespace))
  (namespace-attach-module test-namespace core-module ns)
  (define mdl-out (open-output-string))
  (define stray (open-output-string))
  (define context (make-mdl-context #:input-port (open-input-string "")
                                    #:output-port mdl-out))
  (define failure
    (parameterize ([current-namespace ns] [current-output-port stray])
      (call-with-mdl-context context
        (lambda ()
          (with-handlers ([exn:fail? values])
            (dynamic-require fixture #f)
            #f)))))
  (values failure (get-output-string mdl-out) (get-output-string stray) context ns))

(define (in-context context thunk) (call-with-mdl-context context thunk))
(define (gval name) (mdl-gval (mdl-atom name)))

(test-case "a #lang mdl module prints only its explicit MDL output"
  (define-values (failure mdl-output stray context _ns) (instantiate printing-fixture))
  (check-false failure)
  (check-equal? mdl-output explicit-output)
  ;; No implicit printing of DEFINE, SETG, a LIST, a STRING, FIX values or
  ;; of the values returned by PRINC/PRIN1/PRINT/CRLF, by any printer.
  (check-equal? stray ""))

(test-case "definitions and globals are visible after module instantiation"
  (define-values (failure _out _stray context _ns) (instantiate printing-fixture))
  (check-false failure)
  (in-context context
    (lambda ()
      (check-equal? (gval "LP-X") 5)
      (check-equal? (gval "LP-RESULT") 42)
      (check-equal? (mdl-apply (mdl-atom "LP-INC") 4) 5)
      (check-equal? (mdl-list->list (gval "LP-LIST")) '(4 5 6)))))

(test-case "an error in a top-level form propagates; order is preserved"
  (define-values (failure mdl-output stray context _ns) (instantiate error-fixture))
  (check-pred exn:fail? failure)
  (check-regexp-match #rx"expected MDL FIX or FLOAT" (exn-message failure))
  ;; Forms before the error ran (and printed only their explicit output);
  ;; forms after it did not run.
  (check-equal? mdl-output "before")
  (check-equal? stray "")
  (in-context context
    (lambda ()
      (check-equal? (gval "LE-BEFORE") 1)
      (check-true (mdl-false? (mdl-apply (mdl-atom "GASSIGNED?") (mdl-atom "LE-AFTER")))))))

(test-case "the module has no Racket runtime configuration or Racket REPL"
  (define-values (failure _out _stray _context ns) (instantiate printing-fixture))
  (check-false failure)
  (parameterize ([current-namespace ns])
    ;; racket/base's module body would add a `configure-runtime` submodule
    ;; that configures Racket's printer for a Racket REPL.
    (check-false (module-declared? `(submod ,printing-fixture configure-runtime) #f))
    ;; An interaction in the module's namespace (DrRacket's interactions
    ;; window, `enter!`) is refused instead of being evaluated as Racket and
    ;; printed with Racket's printer: there is no MDL listener yet.
    (define module-ns (module->namespace printing-fixture))
    (check-exn #rx"interactive MDL evaluation is not supported"
               (lambda () (eval '(#%top-interaction . (+ 1 2)) module-ns)))
    ;; Racket's own REPL in that namespace, as DrRacket and `enter!` use it.
    ;; It runs in its own thread so that the REPL, not rackunit's handler,
    ;; reports the error (to current-error-port) and reads on to EOF.
    (define repl-out (open-output-string))
    (define repl-err (open-output-string))
    (parameterize ([current-namespace module-ns]
                   [current-input-port (open-input-string "(+ 1 2)\n")]
                   [current-output-port repl-out]
                   [current-error-port repl-err])
      (thread-wait (thread read-eval-print-loop)))
    (check-regexp-match #rx"interactive MDL evaluation is not supported"
                        (get-output-string repl-err))
    (check-false (regexp-match? #rx"3" (get-output-string repl-out)))))

;; `racket file.mdl`: the user-visible path, in a separate process using the
;; process-wide default context (OUTCHAN follows the host's stdout). The child
;; gets this checkout first in PLTCOLLECTS, so `#lang mdl` resolves here even
;; if another checkout is linked as the `mdl` collection.
(define (run-racket fixture)
  (define out (open-output-string))
  (define err (open-output-string))
  (define status
    (parameterize ([current-output-port out] [current-error-port err]
                   [current-input-port (open-input-string "")]
                   [current-environment-variables
                    (environment-variables-copy (current-environment-variables))])
      (define old (getenv "PLTCOLLECTS"))
      (putenv "PLTCOLLECTS"
              (string-append (path->string (simplify-path project-root))
                             (if old (string-append ":" old) ":")))
      (system*/exit-code (find-exe) (path->string fixture))))
  (values status (get-output-string out) (get-output-string err)))

(test-case "racket file.mdl writes exactly the explicit output"
  (define-values (status out err) (run-racket printing-fixture))
  (check-equal? status 0)
  (check-equal? out explicit-output)
  (check-equal? err ""))

(test-case "racket file.mdl reports a top-level error and exits non-zero"
  (define-values (status out err) (run-racket error-fixture))
  (check-not-equal? status 0)
  (check-equal? out "before")
  (check-regexp-match #rx"expected MDL FIX or FLOAT" err))
