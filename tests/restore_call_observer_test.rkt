#lang racket/base
;; #172 C3: host decision at the game's patched RESTORE call. Default
;; RESTORE stays strict; only an opted-in session gets a decision callback.
(require rackunit racket/runtime-path racket/string
         "../mdl/loader.rkt" "../mdl/runtime/core.rkt")

(define-runtime-path game-root "../.cache/upstream/mdlzork/mdlzork_771212/patched_confusion")

;; No observer retains the exact old strict boundary.
(define unobserved (make-mdl-context))
(call-with-mdl-context
 unobserved
 (lambda ()
   (check-exn #rx"restoring a saved image is not supported"
              (lambda () (mdl-apply (mdl-root-atom "RESTORE") "A.SAVE")))))

;; An opted-in host can report a missing/invalid image without changing
;; game state. The file-spec passed to it is detached from the MDL STRING.
(define observed '())
(define ctx
  (make-mdl-context
   #:restore-observer
   (lambda (caller file-spec)
     (set! observed (cons (list caller file-spec) observed))
     (string-set! file-spec 0 #\X)
     #f)))
(call-with-mdl-context
 ctx
 (lambda ()
   (define spec (string-copy "A.SAVE"))
   (check-true (mdl-false? (mdl-apply (mdl-root-atom "RESTORE") spec)))
   (check-equal? spec "A.SAVE")
   (check-equal? observed (list (list #f "X.SAVE")))
   (check-exn #rx"RESTORE expects one file-spec STRING"
              (lambda () (mdl-apply (mdl-root-atom "RESTORE") 1)))
   (check-equal? (length observed) 1)))

;; An accidental normal return cannot masquerade as a successful restore.
(define bad-return
  (make-mdl-context #:restore-observer (lambda (_caller _spec) 'restored)))
(call-with-mdl-context
 bad-return
 (lambda ()
   (check-exn #rx"restore observer returned unexpectedly"
              (lambda () (mdl-apply (mdl-root-atom "RESTORE") "A.SAVE")))))

;; Host failures and nonlocal transfers keep their identity.
(define marker (gensym 'restore-transfer))
(define transfer
  (make-mdl-context #:restore-observer (lambda (_caller _spec) (raise marker))))
(check-eq? (with-handlers ([(lambda (v) (eq? v marker)) values])
             (call-with-mdl-context
              transfer
              (lambda () (mdl-apply (mdl-root-atom "RESTORE") "A.SAVE"))))
           marker)

;; C1 P6b: SAVE records in the session, but the host reports that no image
;; exists (native ran without SAVEFILE/). The patched DO-RESTORE prints its
;; own leading text before the callback, and SCORE still runs in this session.
(define game-output (open-output-string))
(define game-seen '())
(define game
  (make-mdl-session game-root
                    #:input-port (open-input-string "save\nrestore\nscore\n")
                    #:output-port game-output
                    #:clock (make-fixed-mdl-clock 250776000)
                    #:time-zone 'utc
                    #:restore-observer
                    (lambda (caller file-spec)
                      (set! game-seen (cons (list caller file-spec) game-seen))
                      #f)))
(check-equal? (hash-ref (mdl-session-load! game "77loadall.mud") 'status) "PASS")
(with-handlers ([exn:fail:mdl-input-exhausted? void])
  (mdl-session-run-interactive game "SAVE-IT"))
(check-equal? (length game-seen) 1)
(check-eq? (caar game-seen) (mdl-session-find-atom game "DO-RESTORE"))
(check-equal? (cadar game-seen) "<SAVEFILE>ZORK.SAVE")
(define text (get-output-string game-output))
(check-true (string-contains? text "Saving."))
(check-true (string-contains? text "Restored."))
(check-true (regexp-match? #rx"Your score would be 0 \\[total of 500 points\\], in 3 moves\\." text))

;; A successful adapter will raise a private transfer from inside DO-RESTORE.
;; The host loop must preserve the same value while flushing the game's
;; pre-transfer "Restored." text.
(define game-marker (gensym 'game-restore-transfer))
(define transfer-output (open-output-string))
(define transfer-game
  (make-mdl-session game-root
                    #:input-port (open-input-string "restore\n")
                    #:output-port transfer-output
                    #:clock (make-fixed-mdl-clock 250776000)
                    #:time-zone 'utc
                    #:restore-observer
                    (lambda (caller file-spec)
                      (check-eq? caller (mdl-session-find-atom transfer-game "DO-RESTORE"))
                      (check-equal? file-spec "<SAVEFILE>ZORK.SAVE")
                      (raise game-marker))))
(check-equal? (hash-ref (mdl-session-load! transfer-game "77loadall.mud") 'status) "PASS")
(check-eq? (with-handlers ([(lambda (v) (eq? v game-marker)) values])
             (mdl-session-run-interactive transfer-game "SAVE-IT"))
           game-marker)
(check-true (string-contains? (get-output-string transfer-output) "Restored."))
