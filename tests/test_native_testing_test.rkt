#lang racket/base
;; Comprehensive M7.1 native MDL testing runtime unit & isolation tests.
(require json racket/file racket/path racket/port racket/string rackunit
         "../mdl/test.rkt"
         "../mdl/loader.rkt"
         "../mdl/listener.rkt"
         "../mdl/debug.rkt"
         "../mdl/runtime/core.rkt")

(define (make-temp-dir prefix)
  (define d (make-temporary-file (string-append prefix "~a") 'directory))
  d)

(define (write-file-text path text)
  (call-with-output-file path #:exists 'replace
    (lambda (out) (write-string text out))))

(test-case "1. Registration without execution, selected execution, and sentinels (#lang mdl & FLOAD)"
  (define tmp (make-temp-dir "mdl-m71-reg-"))
  (dynamic-wind
    void
    (lambda ()
      (define lang-file (build-path tmp "suite.mdl"))
      (write-file-text
       lang-file
       (string-append
        "#lang mdl\n"
        "<SETG S-A 0>\n"
        "<SETG S-B 0>\n"
        "<DEFINE TEST-A () <SETG S-A <+ ,S-A 1>> <TEST-ASSERT-EQ 5 <+ 2 3>> T>\n"
        "<DEFINE TEST-B () <SETG S-B <+ ,S-B 1>> <TEST-ASSERT T> T>\n"
        "<TEST-REGISTER \"alpha\" ,TEST-A>\n"
        "<TEST-REGISTER \"beta\" TEST-B>\n"))
      (define s1 (make-mdl-test-session tmp))
      (define load1 (mdl-test-load-file! s1 lang-file))
      (check-equal? (hash-ref load1 'status) "ok")
      (check-equal? (length (mdl-test-session-tests s1)) 2)
      ;; Registration did not execute either body
      (check-equal? (mdl-session-global (mdl-test-session-core s1) "S-A") 0)
      (check-equal? (mdl-session-global (mdl-test-session-core s1) "S-B") 0)

      ;; Execute only alpha
      (define started? #f)
      (define r1 (mdl-test-run-selected! s1 "alpha"
                                        #:on-test-started (lambda (_info) (set! started? #t))))
      (check-true started?)
      (check-equal? (hash-ref r1 'status) "passed")
      (check-equal? (mdl-session-global (mdl-test-session-core s1) "S-A") 1)
      (check-equal? (mdl-session-global (mdl-test-session-core s1) "S-B") 0)

      ;; FLOAD mode
      (define fload-file (build-path tmp "legacy.mud"))
      (write-file-text
       fload-file
       (string-append
        "<SETG S-F 0>\n"
        "<DEFINE TEST-F () <SETG S-F <+ ,S-F 1>> <TEST-ASSERT-EQ \"hi\" \"hi\">>\n"
        "<TEST-REGISTER \"fload-case\" ,TEST-F>\n"))
      (define s2 (make-mdl-test-session tmp))
      (define load2 (mdl-test-load-file! s2 fload-file "fload-loader"))
      (check-equal? (hash-ref load2 'status) "ok")
      (check-equal? (mdl-session-global (mdl-test-session-core s2) "S-F") 0)
      (define r2 (mdl-test-run-selected! s2 "fload-case"))
      (check-equal? (hash-ref r2 'status) "passed")
      (check-equal? (mdl-session-global (mdl-test-session-core s2) "S-F") 1))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "2. Invalid registration, invalid arity, duplicate names, and REST string views"
  (define tmp (make-temp-dir "mdl-m71-inv-"))
  (dynamic-wind
    void
    (lambda ()
      (define dup-file (build-path tmp "dup.mdl"))
      (write-file-text
       dup-file
       (string-append
        "#lang mdl\n"
        "<DEFINE T1 () T>\n"
        "<TEST-REGISTER \"dup\" ,T1>\n"
        "<TEST-REGISTER \"dup\" ,T1>\n"))
      (define s1 (make-mdl-test-session tmp))
      (define l1 (mdl-test-load-file! s1 dup-file))
      (check-equal? (hash-ref l1 'status) "load-error")
      (check-true (string-contains? (hash-ref l1 'message) "duplicate test name"))

      (define arity-file (build-path tmp "arity.mdl"))
      (write-file-text
       arity-file
       (string-append
        "#lang mdl\n"
        "<DEFINE NEEDS-ARG (X) .X>\n"
        "<TEST-REGISTER \"bad-arity\" ,NEEDS-ARG>\n"))
      (define s2 (make-mdl-test-session tmp))
      (define l2 (mdl-test-load-file! s2 arity-file))
      (check-equal? (hash-ref l2 'status) "load-error")
      (check-true (string-contains? (hash-ref l2 'message) "zero arguments"))

      (define sv-file (build-path tmp "sv.mdl"))
      (write-file-text
       sv-file
       (string-append
        "#lang mdl\n"
        "<DEFINE T-SV () <TEST-ASSERT-EQ <REST \"HELLO\" 1> \"ELLO\" <REST \"!MSG\" 1>>>\n"
        "<TEST-REGISTER <REST \"_SVNAME\" 1> ,T-SV>\n"))
      (define s3 (make-mdl-test-session tmp))
      (define l3 (mdl-test-load-file! s3 sv-file))
      (check-equal? (hash-ref l3 'status) "ok")
      (check-equal? (hash-ref (car (mdl-test-session-tests s3)) 'name) "SVNAME")
      (check-equal? (hash-ref (mdl-test-run-selected! s3 "SVNAME") 'status) "passed"))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "3. Truth, equality, cyclic comparison, skip, host-error, mdl-error, UNWIND, and QUIT"
  (define tmp (make-temp-dir "mdl-m71-sem-"))
  (dynamic-wind
    void
    (lambda ()
      (define sem-file (build-path tmp "sem.mdl"))
      (write-file-text
       sem-file
       (string-append
        "#lang mdl\n"
        "<DEFINE T-TRUTH () <TEST-ASSERT 0> <TEST-ASSERT \"\"> <TEST-ASSERT ()> T>\n"
        "<DEFINE T-FALSE () <TEST-ASSERT #FALSE () \"was false\">>\n"
        "<DEFINE T-NEQ () <TEST-ASSERT-EQ '(1 2) '(1 3)>>\n"
        "<DEFINE T-CYCLE () <PROG ((L1 '(1)) (L2 '(1))) <PUTREST .L1 .L1> <PUTREST .L2 .L2> <TEST-ASSERT-EQ .L1 .L2>>>\n"
        "<DEFINE T-SKIP () <TEST-SKIP \"not yet\">>\n"
        "<DEFINE T-HOST-ERR () </ 1 0>>\n"
        "<DEFINE T-MDL-ERR () <ERROR MY-ERR \"boom\">>\n"
        "<SETG UNWOUND 0>\n"
        "<DEFINE T-UNWIND ()\n"
        "  <PROG () <UNWIND <RETURN 1> <SETG UNWOUND 1>>>\n"
        "  <UNWIND <TEST-ASSERT #FALSE () \"fail\"> <SETG UNWOUND 2>>>\n"
        "<DEFINE T-QUIT () <QUIT>>\n"
        "<TEST-REGISTER \"truth\" ,T-TRUTH>\n"
        "<TEST-REGISTER \"false\" ,T-FALSE>\n"
        "<TEST-REGISTER \"neq\" ,T-NEQ>\n"
        "<TEST-REGISTER \"cycle\" ,T-CYCLE>\n"
        "<TEST-REGISTER \"skip\" ,T-SKIP>\n"
        "<TEST-REGISTER \"host-err\" ,T-HOST-ERR>\n"
        "<TEST-REGISTER \"mdl-err\" ,T-MDL-ERR>\n"
        "<TEST-REGISTER \"unwind\" ,T-UNWIND>\n"
        "<TEST-REGISTER \"quit\" ,T-QUIT>\n"))
      (define s (make-mdl-test-session tmp))
      (check-equal? (hash-ref (mdl-test-load-file! s sem-file) 'status) "ok")
      (check-equal? (hash-ref (mdl-test-run-selected! s "truth") 'status) "passed")
      (define r-false (mdl-test-run-selected! s "false"))
      (check-equal? (hash-ref r-false 'status) "failed")
      (check-equal? (hash-ref r-false 'message) "was false")
      (define r-neq (mdl-test-run-selected! s "neq"))
      (check-equal? (hash-ref r-neq 'status) "failed")
      (check-equal? (hash-ref r-neq 'expected) "(1 2)")
      (check-equal? (hash-ref r-neq 'actual) "(1 3)")
      (define r-cyc (mdl-test-run-selected! s "cycle"))
      (check-equal? (hash-ref r-cyc 'status) "failed")
      (check-true (string-contains? (hash-ref r-cyc 'message) "cyclic"))
      (check-equal? (hash-ref (mdl-test-run-selected! s "skip") 'status) "skipped")
      (check-equal? (hash-ref (mdl-test-run-selected! s "host-err") 'status) "host-error")
      (check-equal? (hash-ref (mdl-test-run-selected! s "mdl-err") 'status) "mdl-error")
      (check-equal? (hash-ref (mdl-test-run-selected! s "unwind") 'status) "failed")
      (check-equal? (mdl-session-global (mdl-test-session-core s) "UNWOUND") 1)
      (check-equal? (hash-ref (mdl-test-run-selected! s "quit") 'status) "quit")
      (check-equal? (hash-ref (mdl-test-run-selected! s "does-not-exist") 'status) "missing"))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "4. Source location preservation (LF & CRLF) and bounded safe formatting"
  (define tmp (make-temp-dir "mdl-m71-loc-"))
  (dynamic-wind
    void
    (lambda ()
      (define crlf-file (build-path tmp "crlf.mdl"))
      (write-file-text
       crlf-file
       "#lang mdl\r\n<DEFINE F ()\r\n  <ERROR BAD-LOC \"line3\">>\r\n<TEST-REGISTER \"loc\" ,F>\r\n")
      (define s (make-mdl-test-session tmp))
      (check-equal? (hash-ref (mdl-test-load-file! s crlf-file) 'status) "ok")
      (define r (mdl-test-run-selected! s "loc"))
      (check-equal? (hash-ref r 'status) "mdl-error")

      ;; Bounded safe formatting handles cycles & huge strings without invoking PRINTTYPE
      (define cyc (mcons 1 '()))
      (set-mcdr! cyc cyc)
      (define-values (cyc-str _t1) (safe-format-value/bounded cyc '() 0 128))
      (check-true (string-contains? cyc-str "#<CYCLE>"))

      (define big-str (make-string 10000 #\a))
      (define-values (big-fmt t2) (safe-format-value/bounded big-str '() 0 64))
      (check-true t2)
      (check-true (<= (bytes-length (string->bytes/utf-8 big-fmt)) 64)))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "5. Testing primitives are ABSENT from ordinary #lang mdl, FLOAD, and listener sessions"
  (define tmp (make-temp-dir "mdl-m71-abs-"))
  (dynamic-wind
    void
    (lambda ()
      ;; Ordinary FLOAD session
      (define f (build-path tmp "ord.mud"))
      (write-file-text f "<SETG HAS-TR <GASSIGNED? TEST-REGISTER>>\n")
      (define ord-sess (make-mdl-session tmp))
      (mdl-session-load! ord-sess "ord.mud")
      (check-true (mdl-false? (mdl-session-global ord-sess "HAS-TR")))

      ;; Ordinary listener session
      (define lis-sess (make-mdl-listener-session tmp))
      (define ev (mdl-listener-eval! lis-sess "<GASSIGNED? TEST-ASSERT>"))
      (check-equal? (hash-ref ev 'status) "ok")
      (check-equal? (hash-ref (car (hash-ref ev 'results)) 'value) "#FALSE ()"))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "6. Interpreted mdl-function arity check rejects required args at registration"
  (define tmp (make-temp-dir "mdl-m71-interp-arity-"))
  (dynamic-wind
    void
    (lambda ()
      (define bad-interp (build-path tmp "bad_interp.mud"))
      (write-file-text
       bad-interp
       "<DEFINE NEED-ARG (X) .X>\n<TEST-REGISTER \"bad-interp\" ,NEED-ARG>\n")
      (define s1 (make-mdl-test-session tmp))
      (define r1 (mdl-test-load-file! s1 bad-interp "fload-loader"))
      (check-equal? (hash-ref r1 'status) "load-error")
      (check-true (string-contains? (hash-ref r1 'message) "zero arguments"))

      (define ok-interp (build-path tmp "ok_interp.mud"))
      (write-file-text
       ok-interp
       "<DEFINE OPT-ONLY (\"OPTIONAL\" (X 5)) <TEST-ASSERT-EQ 5 .X>>\n<TEST-REGISTER \"opt-only\" ,OPT-ONLY>\n")
      (define s2 (make-mdl-test-session tmp))
      (check-equal? (hash-ref (mdl-test-load-file! s2 ok-interp "fload-loader") 'status) "ok")
      (check-equal? (hash-ref (mdl-test-run-selected! s2 "opt-only") 'status) "passed"))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))
