#lang racket/base
(require rackunit
         "../mdl/parser.rkt"
         "../mdl/compiler.rkt"
         "../mdl/runtime/core.rkt"
         "../mdl/test.rkt"
         "../mdl/listener.rkt")

(define-namespace-anchor anchor)
(define ns (namespace-anchor->namespace anchor))

(define (run source)
  (call-with-mdl-context
   (make-mdl-context)
   (lambda ()
     (parameterize ([current-namespace ns])
       (for/fold ([value #f]) ([expr (in-list (compile-program (parse-mdl source)))])
         (eval expr))))))

;; 1. Very large constructor requests fail with catchable MDL error BEFORE host allocation.
(check-exn #rx"host safety limit"
           (lambda () (run "<ISTRING 34359738367>")))
(check-exn #rx"host safety limit"
           (lambda () (run "<IVECTOR 34359738367>")))
(check-exn #rx"host safety limit"
           (lambda () (run "<IUVECTOR 34359738367>")))

;; 2. Malformed parameter values are rejected (cannot accidentally disable limits).
(for ([bad (in-list '(0 -1 -100 1.5 "100" () foo))])
  (check-exn #rx"allocation limit must be #f or a positive exact integer"
             (lambda () (current-mdl-max-allocation-elements bad)))
  (check-exn #rx"allocation limit must be #f or a positive exact integer"
             (lambda () (current-mdl-max-string-length bad))))

;; 3. Exact limit, limit+1, and repeated allocations below individual limits.
(parameterize ([current-mdl-max-string-length 10])
  (check-equal? (run "<LENGTH <ISTRING 10 !\\A>>") 10)
  (check-exn #rx"host safety limit"
             (lambda () (run "<ISTRING 11 !\\A>")))
  (check-equal? (run "<STRING \"12345\" \"67890\">") "1234567890")
  (check-exn #rx"host safety limit"
             (lambda () (run "<STRING \"123456\" \"78901\">")))
  ;; Repeated allocations below individual limit succeed.
  (check-equal? (run "<SETG S1 <ISTRING 8 !\\A>> <SETG S2 <ISTRING 8 !\\B>> <+ <LENGTH ,S1> <LENGTH ,S2>>") 16))

(parameterize ([current-mdl-max-allocation-elements 8])
  (check-equal? (run "<LENGTH <IVECTOR 8>>") 8)
  (check-equal? (run "<LENGTH <IUVECTOR 8 1>>") 8)
  (check-exn #rx"host safety limit"
             (lambda () (run "<IVECTOR 9>")))
  (check-exn #rx"host safety limit"
             (lambda () (run "<IUVECTOR 9 1>")))
  ;; Repeated allocations below individual limit succeed.
  (check-equal? (run "<SETG V1 <IVECTOR 8>> <SETG V2 <IVECTOR 8>> <+ <LENGTH ,V1> <LENGTH ,V2>>") 16)
  ;; Initializer side effects MUST NOT run when allocation exceeds limit.
  (let ([ctx (make-mdl-context)])
    (call-with-mdl-context
     ctx
     (lambda ()
       (parameterize ([current-namespace ns])
         (for ([expr (in-list (compile-program (parse-mdl "<SETG SIDE 0>")))])
           (eval expr))
         (check-exn #rx"host safety limit"
                    (lambda ()
                      (for ([expr (in-list (compile-program (parse-mdl "<IVECTOR 9 '<SETG SIDE <+ ,SIDE 1>>>")))])
                        (eval expr))))
         (check-equal?
          (for/fold ([v #f]) ([expr (in-list (compile-program (parse-mdl ",SIDE")))])
            (eval expr))
          0))))))

;; 4. Historical argument error precedence is preserved over host safety limits.
(parameterize ([current-mdl-max-allocation-elements 2]
               [current-mdl-max-string-length 2])
  (check-exn #rx"nonnegative FIX" (lambda () (run "<ISTRING -1>")))
  (check-exn #rx"nonnegative FIX" (lambda () (run "<IVECTOR -1>")))
  (check-exn #rx"nonnegative FIX" (lambda () (run "<IUVECTOR -1>")))
  (check-exn #rx"nonnegative FIX" (lambda () (run "<ISTRING \"bad\">")))
  (check-exn #rx"STRING expects STRING or CHARACTER" (lambda () (run "<STRING 123>"))))

;; 5. GC / BLOAT / DIVERT-AGC semantics remain preserved.
(check-equal?
 (run "<SETG B1 <BLOAT 64>> <SETG V <IVECTOR 4 1>> <NTH ,V 1>")
 1)

;; 6. Limits apply across listener sessions too.
(let ([sess (make-mdl-listener-session (current-directory))])
  (define res (mdl-listener-eval! sess "<ISTRING 34359738367>"))
  (check-equal? (hash-ref res 'status) "error")
  (mdl-listener-close! sess))
