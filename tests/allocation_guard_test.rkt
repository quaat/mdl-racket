#lang racket/base
(require rackunit
         "../mdl/parser.rkt"
         "../mdl/compiler.rkt"
         "../mdl/runtime/core.rkt")

(define-namespace-anchor anchor)
(define ns (namespace-anchor->namespace anchor))

(define (run source)
  (call-with-mdl-context
   (make-mdl-context)
   (lambda ()
     (parameterize ([current-namespace ns])
       (for/fold ([value #f]) ([expr (in-list (compile-program (parse-mdl source)))])
         (eval expr))))))

;; Issue #120: huge sized constructors must fail with a catchable MDL error
;; BEFORE host memory allocation, rather than aborting the Racket VM.
(check-exn #rx"host safety limit"
           (lambda () (run "<ISTRING 34359738367>")))
(check-exn #rx"host safety limit"
           (lambda () (run "<IVECTOR 34359738367>")))
(check-exn #rx"host safety limit"
           (lambda () (run "<IUVECTOR 34359738367>")))

;; Configurable per-session limits apply before allocation (including STRING concat).
(parameterize ([current-mdl-max-string-length 10])
  (check-equal? (run "<LENGTH <ISTRING 10 !\\A>>") 10)
  (check-exn #rx"host safety limit"
             (lambda () (run "<ISTRING 11 !\\A>")))
  (check-equal? (run "<STRING \"12345\" \"67890\">") "1234567890")
  (check-exn #rx"host safety limit"
             (lambda () (run "<STRING \"123456\" \"78901\">"))))

(parameterize ([current-mdl-max-allocation-elements 8])
  (check-equal? (run "<LENGTH <IVECTOR 8>>") 8)
  (check-equal? (run "<LENGTH <IUVECTOR 8 1>>") 8)
  (check-exn #rx"host safety limit"
             (lambda () (run "<IVECTOR 9>")))
  (check-exn #rx"host safety limit"
             (lambda () (run "<IUVECTOR 9 1>"))))

;; Negative and non-FIX lengths preserve historical argument validation errors.
(check-exn #rx"nonnegative FIX"
           (lambda () (run "<ISTRING -1>")))
(check-exn #rx"nonnegative FIX"
           (lambda () (run "<IVECTOR -1>")))
(check-exn #rx"nonnegative FIX"
           (lambda () (run "<IUVECTOR -1>")))
