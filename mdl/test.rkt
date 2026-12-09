#lang racket/base
;; Production native MDL testing runtime (M7.1, session-scoped; built on mdl/loader).
(require racket/file racket/path racket/string
         "parser.rkt" "compiler.rkt" "loader.rkt" "debug.rkt" "runtime/core.rkt")

(provide MAX-REGISTERED-TESTS
         MAX-TEST-NAME-BYTES
         MAX-ERROR-MESSAGE-BYTES
         make-mdl-test-session
         mdl-test-session?
         mdl-test-session-core
         mdl-test-session-root
         mdl-test-session-tests
         mdl-test-load-file!
         mdl-test-run-selected!
         (struct-out exn:fail:mdl-test-registration)
         (struct-out exn:fail:mdl-test-assertion)
         (struct-out exn:fail:mdl-test-skip))

(define MAX-ASSERT-VALUE-BYTES 4096)
(define MAX-ERROR-MESSAGE-BYTES 4096)
(define MAX-REGISTERED-TESTS 4096)
(define MAX-TEST-NAME-BYTES 256)

(define (bound-msg msg)
  (define-values (s _t) (bound-string/status msg MAX-ERROR-MESSAGE-BYTES))
  s)

(struct exn:fail:mdl-test-registration exn:fail () #:transparent)
(struct exn:fail:mdl-test-assertion exn:fail (expected actual expected-truncated? actual-truncated?) #:transparent)
(struct exn:fail:mdl-test-skip exn:fail () #:transparent)

(struct mdl-test-registry (by-name ordered-rev count) #:mutable #:transparent)
(struct mdl-test-session (core root registry [closed? #:mutable]) #:transparent)

(define (canonical-path p)
  (define complete (simplify-path (path->complete-path p) #f))
  (with-handlers ([exn:fail? (lambda (_e) (path->string complete))])
    (path->string (normalize-path complete))))

(define (path-within-root? canon-root canon-file)
  (define rel (find-relative-path (string->path canon-root) (string->path canon-file)))
  (and (path? rel)
       (not (absolute-path? rel))
       (not (eq? (car (explode-path rel)) 'up))))

(define (extract-mdl-string v)
  (and (mdl-string? v)
       (mdl-string-snapshot 'mdl-test v "expected MDL STRING")))

(define (resolve-callable fn-or-atom)
  (define target
    (cond
      [(mdl-atom? fn-or-atom)
       (with-handlers ([exn:fail?
                        (lambda (_e)
                          (raise (exn:fail:mdl-test-registration
                                  (format "TEST-REGISTER: atom '~a' has no global function binding"
                                          (mdl-atom-pname fn-or-atom))
                                  (current-continuation-marks))))])
         (mdl-gval fn-or-atom))]
      [else fn-or-atom]))
  (cond
    [(procedure? target)
     (define min-a (mdl-callable-min-arity target))
     (unless (and (procedure-arity-includes? target 0)
                  (or (not min-a) (= min-a 0)))
       (raise (exn:fail:mdl-test-registration
               "TEST-REGISTER: test function must accept zero arguments"
               (current-continuation-marks))))
     target]
    [(mdl-function? target)
     (define specs
       (with-handlers ([exn:fail? (lambda (_e) #f)])
         (runtime-formal-specs (mdl-function-formals target))))
     (when (or (not specs)
               (ormap (lambda (s) (memq (car s) '(required quoted))) specs))
       (raise (exn:fail:mdl-test-registration
               "TEST-REGISTER: test function must accept zero arguments"
               (current-continuation-marks))))
     target]
    [else
     (raise (exn:fail:mdl-test-registration
             (format "TEST-REGISTER: expected zero-argument FUNCTION or ATOM, got ~a"
                     (mdl-type-name target))
             (current-continuation-marks)))]))

(define (install-test-primitives! core registry)
  (mdl-session-call-in-session
   core
   (lambda ()
     (define (bind-subr! name proc)
       (define atom (mdl-session-atom core name))
       (mdl-define-subr! atom proc))

     (bind-subr!
      "TEST-REGISTER"
      (lambda args
        (unless (= (length args) 2)
          (raise (exn:fail:mdl-test-registration
                  (format "TEST-REGISTER: expected 2 arguments (name, fn), got ~a" (length args))
                  (current-continuation-marks))))
        (define raw-name (car args))
        (define fn-arg (cadr args))
        (define name-str (extract-mdl-string raw-name))
        (unless (and name-str (> (string-length name-str) 0))
          (raise (exn:fail:mdl-test-registration
                  "TEST-REGISTER: expected non-empty MDL STRING test name"
                  (current-continuation-marks))))
        (when (> (bytes-length (string->bytes/utf-8 name-str)) MAX-TEST-NAME-BYTES)
          (raise (exn:fail:mdl-test-registration
                  (format "TEST-REGISTER: test name exceeds ~a-byte limit" MAX-TEST-NAME-BYTES)
                  (current-continuation-marks))))
        (define by-name (mdl-test-registry-by-name registry))
        (when (hash-has-key? by-name name-str)
          (raise (exn:fail:mdl-test-registration
                  (bound-msg (format "TEST-REGISTER: duplicate test name '~a'" name-str))
                  (current-continuation-marks))))
        (define idx (mdl-test-registry-count registry))
        (when (>= idx MAX-REGISTERED-TESTS)
          (raise (exn:fail:mdl-test-registration
                  (format "TEST-REGISTER: registered test count exceeds ~a limit" MAX-REGISTERED-TESTS)
                  (current-continuation-marks))))
        (define fn-val (resolve-callable fn-arg))
        (define entry (hasheq 'name name-str 'fn fn-val 'registrationIndex idx))
        (hash-set! by-name name-str entry)
        (set-mdl-test-registry-ordered-rev!
         registry
         (cons entry (mdl-test-registry-ordered-rev registry)))
        (set-mdl-test-registry-count! registry (+ idx 1))
        (mdl-session-atom core "T")))

     (bind-subr!
      "TEST-ASSERT"
      (lambda args
        (when (or (null? args) (> (length args) 2))
          (error 'TEST-ASSERT "expected 1 or 2 arguments, got ~a" (length args)))
        (define cond-val (car args))
        (define msg-str
          (bound-msg
           (if (null? (cdr args))
               "Assertion failed"
               (or (extract-mdl-string (cadr args)) "Assertion failed"))))
        (if (mdl-truthy? cond-val)
            (mdl-session-atom core "T")
            (let-values ([(act-str act-trunc?)
                          (safe-format-value/bounded cond-val '() 0 MAX-ASSERT-VALUE-BYTES)])
              (raise (exn:fail:mdl-test-assertion
                      msg-str
                      (current-continuation-marks)
                      "truthy (non-FALSE)"
                      act-str
                      #f
                      act-trunc?))))))

     (bind-subr!
      "TEST-ASSERT-EQ"
      (lambda args
        (when (or (< (length args) 2) (> (length args) 3))
          (error 'TEST-ASSERT-EQ "expected 2 or 3 arguments, got ~a" (length args)))
        (define expected-val (car args))
        (define actual-val (cadr args))
        (define custom-msg (if (= (length args) 3) (extract-mdl-string (caddr args)) #f))
        (define eq-ok?
          (with-handlers ([exn:fail?
                           (lambda (e)
                             (let-values ([(exp-str exp-trunc?)
                                           (safe-format-value/bounded expected-val '() 0 MAX-ASSERT-VALUE-BYTES)]
                                          [(act-str act-trunc?)
                                           (safe-format-value/bounded actual-val '() 0 MAX-ASSERT-VALUE-BYTES)])
                               (raise (exn:fail:mdl-test-assertion
                                       (bound-msg (format "TEST-ASSERT-EQ comparison error: ~a" (exn-message e)))
                                       (current-continuation-marks)
                                       exp-str
                                       act-str
                                       exp-trunc?
                                       act-trunc?))))])
            (mdl-equal? expected-val actual-val)))
        (if eq-ok?
            (mdl-session-atom core "T")
            (let-values ([(exp-str exp-trunc?)
                          (safe-format-value/bounded expected-val '() 0 MAX-ASSERT-VALUE-BYTES)]
                         [(act-str act-trunc?)
                          (safe-format-value/bounded actual-val '() 0 MAX-ASSERT-VALUE-BYTES)])
              (raise (exn:fail:mdl-test-assertion
                      (bound-msg (or custom-msg (format "Expected ~a, got ~a" exp-str act-str)))
                      (current-continuation-marks)
                      exp-str
                      act-str
                      exp-trunc?
                      act-trunc?))))))

     (bind-subr!
      "TEST-SKIP"
      (lambda args
        (when (> (length args) 1)
          (error 'TEST-SKIP "expected 0 or 1 arguments, got ~a" (length args)))
        (define reason
          (bound-msg
           (if (null? args)
               "Test skipped"
               (or (extract-mdl-string (car args)) "Test skipped"))))
        (raise (exn:fail:mdl-test-skip reason (current-continuation-marks))))))))

(define (make-mdl-test-session root-dir
                               #:output-port [output-port #f]
                               #:input-port [input-port #f])
  (define canon-root (canonical-path root-dir))
  (define core (make-mdl-session canon-root
                                 #:output-port output-port
                                 #:input-port input-port))
  (define registry (mdl-test-registry (make-hash) '() 0))
  (install-test-primitives! core registry)
  (mdl-test-session core canon-root registry #f))

(define (mdl-test-session-tests session)
  (for/list ([entry (in-list (reverse (mdl-test-registry-ordered-rev (mdl-test-session-registry session))))])
    (hasheq 'name (hash-ref entry 'name)
            'registrationIndex (hash-ref entry 'registrationIndex))))

(define (detect-test-mode raw-text)
  (if (regexp-match? #px"^[ \t]*#lang[ \t]+mdl(?:[ \t]|$|\r|\n)" raw-text)
      "lang-mdl"
      "fload-loader"))

(define (mdl-test-load-file! session entry-file [requested-mode #f])
  (define core (mdl-test-session-core session))
  (define canon-root (mdl-test-session-root session))
  (define entry-path (if (string? entry-file) (string->path entry-file) entry-file))
  (define anchored-entry (if (relative-path? entry-path) (build-path canon-root entry-path) entry-path))
  (define canon-entry (canonical-path anchored-entry))
  (unless (path-within-root? canon-root canon-entry)
    (raise (exn:fail:mdl-test-registration
            (bound-msg (format "Test file '~a' is outside project root '~a'" canon-entry canon-root))
            (current-continuation-marks))))
  (define raw-text (file->string canon-entry))
  (define mode (or requested-mode (detect-test-mode raw-text)))
  (define t0 (current-inexact-milliseconds))
  (define load-outcome
    (with-handlers ([exn:break?
                     (lambda (_e)
                       (hasheq 'status "cancelled" 'message "Test initialization interrupted"))]
                    [mdl-quit-signal?
                     (lambda (_q)
                       (hasheq 'status "quit" 'message "Test file called QUIT during initialization"))]
                    [exn:fail:mdl-test-registration?
                     (lambda (e)
                       (hasheq 'status "load-error" 'message (bound-msg (exn-message e))))]
                    [exn:fail:mdl-load?
                     (lambda (e)
                       (hasheq 'status "load-error" 'message (bound-msg (exn-message e))))]
                    [exn:fail:mdl-reader?
                     (lambda (e)
                       (hasheq 'status "load-error"
                               'message (bound-msg (exn-message e))
                               'line (exn:fail:mdl-reader-line e)
                               'column (exn:fail:mdl-reader-column e)))]
                    [exn:fail?
                     (lambda (e)
                       (hasheq 'status "load-error" 'message (bound-msg (exn-message e))))])
      (cond
        [(equal? mode "fload-loader")
         (define rel (path->string (find-relative-path (string->path canon-root) (string->path canon-entry))))
         (define res (mdl-session-load! core rel))
         (define status-str (hash-ref res 'status "FAIL"))
         (cond
           [(equal? status-str "PASS")
            (hasheq 'status "ok")]
           [(equal? status-str "QUIT")
            (hasheq 'status "quit" 'message "Test file called QUIT during initialization")]
           [else
            (let* ([fail (hash-ref res 'failure #f)]
                   [raw-msg
                    (cond
                      [(hash? fail) (format "~a" (hash-ref fail 'exception "FLOAD failed"))]
                      [(equal? status-str "PARTIAL") "FLOAD ended with PARTIAL status"]
                      [else (format "FLOAD failed with status ~a" status-str)])])
              (hasheq 'status "load-error" 'message (bound-msg raw-msg)))])]
        [(equal? mode "lang-mdl")
         (mdl-session-eval-lang-mdl! core canon-entry raw-text)
         (hasheq 'status "ok")]
        [else
         (hasheq 'status "load-error" 'message (bound-msg (format "Unsupported test mode '~a'" mode)))])))
  (define init-ms (inexact->exact (round (- (current-inexact-milliseconds) t0))))
  (hash-set (hash-set load-outcome 'initDurationMs init-ms) 'source canon-entry))

(define (mdl-test-run-selected! session test-name #:on-test-started [on-test-started #f])
  (define core (mdl-test-session-core session))
  (define by-name (mdl-test-registry-by-name (mdl-test-session-registry session)))
  (cond
    [(not (hash-has-key? by-name test-name))
     (hasheq 'status "missing"
             'name test-name
             'durationMs 0
             'message (bound-msg (format "Test '~a' was not registered" test-name)))]
    [else
     (define entry (hash-ref by-name test-name))
     (define fn-val (hash-ref entry 'fn))
     (define reg-idx (hash-ref entry 'registrationIndex))
     (define mdl-errors-before (length (mdl-session-mdl-errors core)))
     (when on-test-started
       (on-test-started (hasheq 'name test-name 'registrationIndex reg-idx)))
     (define t0 (current-inexact-milliseconds))
     (define outcome
       (with-handlers ([exn:fail:mdl-test-assertion?
                        (lambda (e)
                          (hasheq 'status "failed"
                                  'message (exn-message e)
                                  'expected (exn:fail:mdl-test-assertion-expected e)
                                  'actual (exn:fail:mdl-test-assertion-actual e)
                                  'expectedTruncated (exn:fail:mdl-test-assertion-expected-truncated? e)
                                  'actualTruncated (exn:fail:mdl-test-assertion-actual-truncated? e)))]
                       [exn:fail:mdl-test-skip?
                        (lambda (e)
                          (hasheq 'status "skipped" 'message (exn-message e)))]
                       [exn:break?
                        (lambda (_e)
                          (hasheq 'status "cancelled" 'message "Test execution interrupted"))]
                       [mdl-quit-signal?
                        (lambda (_q)
                          (hasheq 'status "quit" 'message "Test called QUIT"))]
                       [exn:fail?
                        (lambda (e)
                          (define mdl-errors-after (length (mdl-session-mdl-errors core)))
                          (define status (if (> mdl-errors-after mdl-errors-before) "mdl-error" "host-error"))
                          (hasheq 'status status 'message (bound-msg (exn-message e))))])
         (mdl-session-call-in-session
          core
          (lambda ()
            (if (procedure? fn-val)
                (fn-val)
                (mdl-apply-evaluated fn-val '()))))
         (hasheq 'status "passed")))
     (define duration-ms (inexact->exact (round (- (current-inexact-milliseconds) t0))))
     (hash-set (hash-set (hash-set outcome 'name test-name) 'registrationIndex reg-idx)
               'durationMs duration-ms)]))
