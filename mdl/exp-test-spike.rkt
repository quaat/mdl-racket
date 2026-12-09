#lang racket/base
;; Experimental M7.0 native testing feasibility spike (DO NOT MERGE TO MAIN).
(require json racket/cmdline racket/file racket/path racket/port racket/string
         "parser.rkt" "compiler.rkt" "loader.rkt" "runtime/core.rkt")

(provide install-exp-test-primitives! run-exp-spike-file!)

(struct exn:fail:mdl-test-assertion exn:fail (expected actual) #:transparent)

(define (safe-prin1 v)
  (with-handlers ([exn:fail? (lambda (_e) (format "~s" v))])
    (mdl-value->prin1-string v)))

(define (strip-lang-mdl-first-line text)
  (define m (regexp-match #px"^([ \t]*#lang[ \t]+mdl(?:[ \t].*)?)(\r?\n|$)" text))
  (if m
      (substring text (string-length (car m)))
      text))

(define (write-framed-json! out obj)
  (define payload (jsexpr->bytes obj))
  (define header (string->bytes/utf-8 (format "Content-Length: ~a\r\n\r\n" (bytes-length payload))))
  (write-bytes header out)
  (write-bytes payload out)
  (flush-output out))

(define (install-exp-test-primitives! session registry)
  (mdl-session-call-in-session
   session
   (lambda ()
     (define (bind-subr! name proc)
       (define atom (mdl-session-atom session name))
       (mdl-define-subr! atom proc))

     (bind-subr!
      "TEST-REGISTER"
      (lambda (test-name fn-val)
        (unless (string? test-name)
          (error 'TEST-REGISTER "expected STRING test name, got ~a" (safe-prin1 test-name)))
        (hash-set! registry test-name fn-val)
        (mdl-session-atom session "T")))

     (bind-subr!
      "TEST-ASSERT"
      (lambda (cond-val [msg "Assertion failed"])
        (if (mdl-truthy? cond-val)
            (mdl-session-atom session "T")
            (raise (exn:fail:mdl-test-assertion
                    (if (string? msg) msg "Assertion failed")
                    (current-continuation-marks)
                    "truthy"
                    (safe-prin1 cond-val))))))

     (bind-subr!
      "TEST-ASSERT-EQ"
      (lambda (expected actual [msg #f])
        (if (mdl-equal? expected actual)
            (mdl-session-atom session "T")
            (let ([exp-str (safe-prin1 expected)]
                  [act-str (safe-prin1 actual)])
              (raise (exn:fail:mdl-test-assertion
                      (if (string? msg)
                          msg
                          (format "Expected ~a, got ~a" exp-str act-str))
                      (current-continuation-marks)
                      exp-str
                      act-str)))))))))

(define (load-spike-file! session root-dir file-path)
  (define canon (path->string (simplify-path (path->complete-path file-path) #f)))
  (define raw-text (file->string canon))
  (define lang-mdl? (regexp-match? #px"^[ \t]*#lang[ \t]+mdl(?:[ \t]|$|\r|\n)" raw-text))
  (if (not lang-mdl?)
      (let ([rel (path->string (find-relative-path root-dir (string->path canon)))])
        (mdl-session-load! session rel))
      (mdl-session-call-in-session
       session
       (lambda ()
         (define source-text (strip-lang-mdl-first-line raw-text))
         (define (read-eval percent-node)
           (define value (eval (compile-expression (mdl-node-value percent-node))))
           (mdl-node 'read-value (mdl-register-read-value! value)
                     (mdl-node-line percent-node) (mdl-node-column percent-node)))
         (define next-node
           (make-mdl-node-reader source-text #:source canon #:read-eval read-eval))
         (define nodes
           (let loop ([acc '()])
             (define n (next-node))
             (if (or (not n) (eof-object? n)) (reverse acc) (loop (cons n acc)))))
         (define compiled-forms
           (parameterize ([current-mdl-compile-source canon])
             (compile-program nodes)))
         (for ([form (in-list compiled-forms)])
           (eval form))))))

(define (run-exp-spike-file! file-path
                             #:test-name [test-name #f]
                             #:request-id [req-id "req-1"]
                             #:check-globals [check-globals '()]
                             #:on-test-started [on-test-started #f])
  (define canon (path->string (simplify-path (path->complete-path file-path) #f)))
  (define root-dir (path-only canon))
  (define captured-out (open-output-string))
  (define session (make-mdl-session root-dir #:output-port captured-out))
  (define registry (make-hash))
  (install-exp-test-primitives! session registry)
  (load-spike-file! session root-dir canon)
  (define (read-sentinels)
    (for/hasheq ([g (in-list check-globals)])
      (values (string->symbol g)
              (with-handlers ([exn:fail? (lambda (_e) "UNASSIGNED")])
                (safe-prin1 (mdl-session-global session g))))))
  (cond
    [(not test-name)
     (hasheq 'event "testInventory"
             'requestId req-id
             'tests (sort (hash-keys registry) string<?)
             'sentinels (read-sentinels)
             'capturedStdout (get-output-string captured-out))]
    [(not (hash-has-key? registry test-name))
     (hasheq 'event "testResult"
             'requestId req-id
             'testId test-name
             'status "missing"
             'durationMs 0
             'source (hasheq 'file canon)
             'sentinels (read-sentinels)
             'message (format "Test '~a' was not registered" test-name)
             'capturedStdout (get-output-string captured-out))]
    [else
     (define fn-val (hash-ref registry test-name))
     (when on-test-started
       (on-test-started test-name))
     (define t0 (current-inexact-milliseconds))
     (define outcome
       (with-handlers ([exn:fail:mdl-test-assertion?
                        (lambda (e)
                          (hasheq 'status "failed"
                                  'message (exn-message e)
                                  'expected (exn:fail:mdl-test-assertion-expected e)
                                  'actual (exn:fail:mdl-test-assertion-actual e)))]
                       [exn:fail?
                        (lambda (e)
                          (hasheq 'status "error"
                                  'message (exn-message e)))])
         (mdl-session-call-in-session
          session
          (lambda ()
            (if (procedure? fn-val)
                (fn-val)
                (mdl-apply fn-val))))
         (hasheq 'status "passed")))
     (define duration-ms (inexact->exact (round (- (current-inexact-milliseconds) t0))))
     (define base
       (hasheq 'event "testResult"
               'requestId req-id
               'testId test-name
               'status (hash-ref outcome 'status)
               'durationMs duration-ms
               'source (hasheq 'file canon)
               'sentinels (read-sentinels)
               'capturedStdout (get-output-string captured-out)))
     (define with-msg
       (if (hash-has-key? outcome 'message)
           (hash-set base 'message (hash-ref outcome 'message))
           base))
     (define with-exp
       (if (hash-has-key? outcome 'expected)
           (hash-set with-msg 'expected (hash-ref outcome 'expected))
           with-msg))
     (if (hash-has-key? outcome 'actual)
         (hash-set with-exp 'actual (hash-ref outcome 'actual))
         with-exp)]))

(module+ main
  (define mode-list? #f)
  (define target-test #f)
  (define req-id "req-1")
  (define check-globals '())
  (define file-path
    (command-line
     #:program "exp-test-spike"
     #:once-each
     [("--list") "List registered tests without executing bodies" (set! mode-list? #t)]
     [("--test") name "Execute only the named registered test" (set! target-test name)]
     [("--req-id") id "Request identifier" (set! req-id id)]
     [("--check-globals") names "Comma-separated global names to inspect" (set! check-globals (string-split names ","))]
     #:args (file)
     file))
  (define protocol-out (current-output-port))
  (define result
    (run-exp-spike-file! file-path
                         #:test-name (if mode-list? #f target-test)
                         #:request-id req-id
                         #:check-globals check-globals
                         #:on-test-started
                         (lambda (tid)
                           (write-framed-json! protocol-out
                                               (hasheq 'event "testStarted"
                                                       'requestId req-id
                                                       'testId tid)))))
  (write-framed-json! protocol-out result))
