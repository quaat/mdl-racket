#lang racket/base
;; #172 C3 vertical slice: observe the actual game SAVE call before demons.
;; Native C1 P2: after `save`, MOVES=8 and lamp CTICK=348; the image itself
;; has MOVES=8 and CTICK=349. No source or RNG override is used here.
(require rackunit racket/runtime-path
         "../mdl/parser.rkt" "../mdl/compiler.rkt"
         "../mdl/loader.rkt" "../mdl/runtime/core.rkt")

(define-runtime-path game-root "../.cache/upstream/mdlzork/mdlzork_771212/patched_confusion")
(define commands
  (string-append "north\neast\nopen window\nwest\nwest\ntake lamp\n"
                 "turn on lamp\nsave\n"))
(define seen '())
(define session #f)
(define nested-seen '())
(define nested
  (make-mdl-session game-root
                    #:save-observer
                    (lambda (caller _file-spec)
                      (set! nested-seen (cons caller nested-seen)))))
(define (lamp-tick)
  (mdl-session-call session "CTICK" (mdl-session-global session "LNTIN")))
(set! session
      (make-mdl-session game-root
                        #:input-port (open-input-string commands)
                        #:output-port (open-output-string)
                        #:clock (make-fixed-mdl-clock 250776000)
                        #:time-zone 'utc
                        #:save-observer
                        (lambda (caller file-spec)
                          (when (eq? caller (mdl-session-find-atom session "DO-SAVE"))
                            ;; A host call into a different session has no
                            ;; lexical caller from this session.
                            (mdl-session-call nested "SAVE" "NESTED.SAVE"))
                          (set! seen (cons (list caller file-spec
                                                 (and (eq? caller
                                                           (mdl-session-find-atom session "DO-SAVE"))
                                                      (mdl-session-global session "MOVES"))
                                                 (and (eq? caller
                                                           (mdl-session-find-atom session "DO-SAVE"))
                                                      (lamp-tick)))
                                           seen)))))
(check-equal? (hash-ref (mdl-session-load! session "77loadall.mud") 'status) "PASS")
(with-handlers ([exn:fail:mdl-input-exhausted? void])
  (mdl-session-run-interactive session "SAVE-IT"))
(define observations (reverse seen))
(check-equal? (length observations) 2)
(check-eq? (caar observations) (mdl-session-find-atom session "SAVE-IT"))
(define game-save (cadr observations))
(check-eq? (car game-save) (mdl-session-find-atom session "DO-SAVE"))
(check-equal? (cadr game-save) "<SAVEFILE>ZORK.SAVE")
(check-equal? (caddr game-save) 8)
(check-equal? (cadddr game-save) 349)
(check-equal? (lamp-tick) 348)
(check-equal? nested-seen (list #f))
(define seen-count (length seen))
(check-exn #rx"SAVE file-spec must be STRING"
           (lambda () (mdl-session-call session "SAVE" 1)))
(check-equal? (length seen) seen-count)

;; The observer is session-owned. Its file-spec is detached from the M3
;; record; mutating the callback's copy does not alter that record or MDL.
(define callback-count 0)
(define ctx
  (make-mdl-context
   #:save-observer
   (lambda (caller file-spec)
     (check-false caller)
     (set! callback-count (add1 callback-count))
     (string-set! file-spec 0 #\X))))
(call-with-mdl-context
 ctx
 (lambda ()
   (check-equal? (mdl-apply (mdl-root-atom "SAVE") "A.SAVE") "SAVED")
   (check-equal? (mdl-save-record-file-spec (car (mdl-save-records))) "A.SAVE")))
(define other (make-mdl-context))
(call-with-mdl-context
 other
 (lambda ()
   (check-equal? (mdl-apply (mdl-root-atom "SAVE") "B.SAVE") "SAVED")
   (check-equal? (mdl-save-record-file-spec (car (mdl-save-records))) "B.SAVE")))
(check-equal? callback-count 1)

;; A host callback failure remains a host failure; it is never converted
;; into an MDL success or a swallowed FALSE result.
(define failing
  (make-mdl-context #:save-observer
                    (lambda (_caller _file-spec) (error 'save-host "sentinel"))))
(call-with-mdl-context
 failing
 (lambda ()
   (check-exn #rx"save-host: sentinel"
              (lambda () (mdl-apply (mdl-root-atom "SAVE") "C.SAVE")))))

;; #216 / ADR-0070: a host that could not write the image says so by
;; returning mdl-save-not-written. SAVE then returns #FALSE (), the value
;; pinned Confusion's SAVE returns when it cannot open its file
;; (SEMANTICS, SAVE). The call is still recorded. Any other observer value
;; leaves the ADR-0048 result "SAVED".
(define not-written
  (make-mdl-context #:save-observer
                    (lambda (_caller file-spec)
                      (if (equal? file-spec "FAIL.SAVE") mdl-save-not-written 'ignored))))
(call-with-mdl-context
 not-written
 (lambda ()
   (define failed (mdl-apply (mdl-root-atom "SAVE") "FAIL.SAVE"))
   (check-true (mdl-false? failed))
   (check-equal? (mdl-false-payload failed) '())
   (check-equal? (mdl-save-record-file-spec (car (mdl-save-records))) "FAIL.SAVE")
   (check-equal? (mdl-apply (mdl-root-atom "SAVE") "OK.SAVE") "SAVED")
   (check-equal? (length (mdl-save-records)) 2)))

;; Interpreted FUNCTIONs have no retained definition ATOM. Their bodies
;; cannot inherit the enclosing compiled FUNCTION's SAVE caller identity;
;; raw argument evaluation still belongs to the enclosing caller.
(define-namespace-anchor anchor)
(define test-ns (namespace-anchor->namespace anchor))
(define interpreted-seen '())
(define interpreted-context
  (make-mdl-context
   #:save-observer
   (lambda (caller file-spec)
     (set! interpreted-seen (cons (list caller file-spec) interpreted-seen)))))
(parameterize ([current-namespace test-ns])
  (call-with-mdl-context
   interpreted-context
   (lambda ()
     (for ([expr (in-list (compile-program
                           (parse-mdl
                            (string-append
                             "<DEFINE INNER ('X) <SAVE \"BODY.SAVE\">> "
                             "<DEFINE IDENTITY (X) .X> "
                             "<DEFINE OUTER () <INNER 'A> "
                             "<IDENTITY <SAVE \"ARG.SAVE\">>> "
                             "<OUTER>"))))])
       (eval expr))
     (define observed (reverse interpreted-seen))
     (check-equal? (length observed) 2)
     (check-false (caar observed))
     (check-equal? (cadar observed) "BODY.SAVE")
     (check-eq? (caadr observed) (mdl-atom "OUTER"))
     (check-equal? (cadadr observed) "ARG.SAVE"))))
