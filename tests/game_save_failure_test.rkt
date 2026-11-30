#lang racket/base
;; #216 / ADR-0070: a recoverable storage failure during the game's `save`
;; keeps the session, says plainly on the host's error port that the game
;; was NOT saved, never presents the save as successful, and leaves the
;; previous save in place. Internal failures and policy refusals stay
;; strict. Failures are injected through save-store.rkt's
;; current-save-store-fault (in process) and through a real change of the
;; save directory's mode while a fresh process is running (both launch
;; paths: the command line and run-zork, which DrRacket uses).
(require rackunit racket/async-channel racket/file racket/list racket/path racket/port
         racket/runtime-path racket/string
         "../mdl/loader.rkt" "../zork/game-command.rkt" "../zork/save-store.rkt"
         "../zork/main.rkt")

(define-runtime-path launcher "../zork/cli.rkt")
(define-runtime-path library "../zork/main.rkt")
(define-runtime-path loader-module "../mdl/loader.rkt")
(define epoch 250776000)
(define slot-file (string-append game-image-slot ".save"))
(define not-saved-text
  "zork: ignore the game's \"Saving\\.\" message; your earlier save, if any, was not replaced\\. You can keep playing and try `save` again\\.\n")
(define not-saved-rx
  (regexp (string-append "^zork: the game was NOT saved: [^\n]+\n" not-saved-text "$")))
(define unconfirmed-rx
  #rx"^zork: your game was saved, but the save could not be confirmed on disk: [^\n]+\nzork: after a system crash, `restore` may bring back your previous save; try `save` again\\.\n$")
(define north-side "You are facing the north side of a white house")

(define (injected-at phase)
  (lambda (p)
    (when (eq? p phase)
      (raise (exn:fail:filesystem (format "injected ~a failure" p)
                                  (current-continuation-marks))))))

(define dir (make-temporary-file "save-failure-~a" 'directory))
(file-or-directory-permissions dir #o700)

;; Plays COMMANDS in process. Returns (values outcome-kind stdout stderr failures).
(define (play commands #:fault [fault #f] #:guard [guard #f])
  (define out (open-output-string))
  (define err (open-output-string))
  (define failures '())
  (define outcome
    (parameterize ([current-error-port err]
                   [current-save-store-fault fault]
                   [current-security-guard (or guard (current-security-guard))])
      (game-command-play
       #:input (open-input-string commands) #:output out
       #:clock (make-fixed-mdl-clock epoch) #:time-zone 'utc #:save-dir dir
       #:on-save-failure (lambda (e) (set! failures (cons e failures))))))
  (values (mdl-session-outcome-kind outcome) (get-output-string out)
          (get-output-string err) (reverse failures)))

(define (slot-bytes) (load-slot dir game-image-slot))
(define (no-temporary-files)
  (check-equal? (map path->string (directory-list dir)) (list slot-file)))

(dynamic-wind
 void
 (lambda ()
   ;; A successful save is silent on the error port and reports nothing.
   (define-values (k0 out0 err0 f0) (play "north\nsave\nquit\ny\n"))
   (check-equal? k0 'quit)
   (check-equal? err0 "")
   (check-equal? f0 '())
   (define image-a (slot-bytes))

   ;; Each recoverable phase before the replacing rename: the game prints its
   ;; own "Saving." (the game is unchanged), the launcher says the game was
   ;; NOT saved, play continues, and the previous save is untouched.
   (for ([phase '(start temporary write fsync rename)])
     (define-values (k out err failures)
       (play "north\neast\nsave\nscore\nquit\ny\n" #:fault (injected-at phase)))
     (check-equal? k 'quit (format "~a: session continues to QUIT" phase))
     (check-regexp-match not-saved-rx err)
     (check-regexp-match (pregexp (format "injected ~a failure" phase)) err)
     (check-regexp-match #rx"Saving\\.\r?\n>\r?\nYour score would be" out)
     (check-equal? (length failures) 1)
     (check-true (exn:fail:save-store? (car failures)))
     (check-equal? (slot-bytes) image-a (format "~a: previous save preserved" phase))
     (no-temporary-files))

   ;; A failure after the rename: the new image is in place, but it is not
   ;; presented as safely saved.
   (define-values (k1 out1 err1 f1)
     (play "north\neast\nsave\nquit\ny\n" #:fault (injected-at 'directory-fsync)))
   (check-equal? k1 'quit)
   (check-regexp-match unconfirmed-rx err1)
   (check-equal? (length f1) 1)
   (check-not-equal? (slot-bytes) image-a)
   (game-image-validate (slot-bytes))
   (save-slot! dir game-image-slot image-a)

   ;; The same after a RESTORE: the restored session's later saves go
   ;; through the same store.
   (define-values (k2 out2 err2 f2)
     (play "restore\nsave\nscore\nquit\ny\n" #:fault (injected-at 'rename)))
   (check-equal? k2 'quit)
   (check-regexp-match #rx">Restored\\.\r?\n" out2)
   (check-true (string-contains? out2 north-side))
   (check-regexp-match not-saved-rx err2)
   (check-equal? (length f2) 1)
   (check-regexp-match #rx"Saving\\.\r?\n>\r?\nYour score would be" out2)
   (check-equal? (slot-bytes) image-a)

   ;; Two failed saves in one session are each reported; a later successful
   ;; save in the same session then replaces the previous save.
   (define attempts 0)
   (define-values (k3 out3 err3 f3)
     (play "north\nsave\nsave\nsave\nquit\ny\n"
           #:fault (lambda (p)
                     (when (eq? p 'start) (set! attempts (add1 attempts)))
                     (when (and (eq? p 'rename) (<= attempts 2))
                       ((injected-at 'rename) p)))))
   (check-equal? k3 'quit)
   (check-equal? (length f3) 2)
   (check-equal? (length (regexp-match* #rx"zork: the game was NOT saved" err3)) 2)
   (check-not-equal? (slot-bytes) image-a)
   ;; That image's history contains the two failed SAVE calls. Replaying
   ;; them returns "SAVED" where the live calls returned #FALSE (); DO-SAVE
   ;; ignores the value, so the image restores cleanly (ADR-0070).
   (define-values (k3r out3r err3r f3r) (play "restore\nlook\nquit\ny\n"))
   (check-equal? k3r 'quit)
   (check-equal? err3r "")
   (check-equal? f3r '())
   (check-regexp-match #rx">Restored\\.\r?\nYou are facing the north side of a white house" out3r)
   (save-slot! dir game-image-slot image-a)

   ;; A non-filesystem failure inside the store is not a storage failure:
   ;; it escapes the session (strict), and nothing is replaced.
   (check-exn #rx"injected plain failure"
              (lambda ()
                (play "north\nsave\nquit\ny\n"
                      #:fault (lambda (p)
                                (when (eq? p 'write) (error 'store "injected plain failure"))))))
   (check-equal? (slot-bytes) image-a)
   (no-temporary-files)

   ;; A pinned-source read failing while SAVE validates the image stays
   ;; strict, even as a file-system error: only the save directory's own
   ;; checks and the slot write are storage.
   (define booted? #f)
   (define source-guard
     (make-security-guard
      (current-security-guard)
      (lambda (_who path modes)
        (when (and booted? path (memq 'read modes)
                   (equal? (file-name-from-path path) (string->path "77patch.mud")))
          (raise (exn:fail:filesystem "injected source read failure"
                                      (current-continuation-marks)))))
      void))
   (define scripted (open-input-string "north\nsave\nquit\ny\n"))
   (define booting-input
     (make-input-port 'booting (lambda (buf) (set! booted? #t) (read-bytes-avail!* buf scripted 0 1))
                      #f void))
   (check-exn #rx"injected source read failure"
              (lambda ()
                (parameterize ([current-security-guard source-guard]
                               [current-error-port (open-output-string)])
                  (game-command-play #:input booting-input #:output (open-output-string)
                                     #:clock (make-fixed-mdl-clock epoch) #:time-zone 'utc
                                     #:save-dir dir))))
   (check-equal? (slot-bytes) image-a)

   ;; A security-guard refusal is a policy decision, not a storage failure:
   ;; it stays strict (ADR-0070), and nothing is written.
   (define refuse-rename
     (make-security-guard
      (current-security-guard)
      (lambda (who _path _modes)
        (when (eq? who 'rename-file-or-directory)
          (error 'save-failure-test "rename refused by policy")))
      void))
   (check-exn #rx"rename refused by policy"
              (lambda () (play "north\nsave\nquit\ny\n" #:guard refuse-rename)))
   (check-equal? (slot-bytes) image-a)
   (no-temporary-files)

   ;; A slot replaced by a symbolic link is refused and its target untouched.
   (define outside (make-temporary-file "save-failure-outside-~a"))
   (define slot-path* (build-path dir slot-file))
   (rename-file-or-directory slot-path* (build-path dir "kept"))
   (make-file-or-directory-link outside slot-path*)
   (define-values (k4 out4 err4 f4) (play "north\nsave\nquit\ny\n"))
   (check-equal? k4 'quit)
   (check-regexp-match not-saved-rx err4)
   (check-regexp-match #rx"symbolic link" err4)
   (check-equal? (file->bytes outside) #"")
   (delete-file slot-path*)
   (delete-file outside)
   (rename-file-or-directory (build-path dir "kept") slot-path*)
   (check-equal? (slot-bytes) image-a)

   ;; run-zork (the DrRacket path) passes failures to its caller.
   (define seen 0)
   (define drr-err (open-output-string))
   (define result
     (parameterize ([current-error-port drr-err]
                    [current-save-store-fault (injected-at 'write)])
       (run-zork #:input (open-input-string "north\nsave\nquit\ny\n")
                 #:output (open-output-string) #:notice? #f
                 #:clock (make-fixed-mdl-clock epoch) #:time-zone 'utc
                 #:game-save-dir dir
                 #:on-save-failure (lambda (_e) (set! seen (add1 seen))))))
   (check-equal? (zork-result-kind result) 'quit)
   (check-equal? seen 1)
   (check-regexp-match not-saved-rx (get-output-string drr-err))
   (check-equal? (slot-bytes) image-a))
 (lambda () (delete-directory/files dir)))

;; ---------------------------------------------------------------------------
;; Fresh processes, both launch paths. The save directory's mode is changed
;; while the game is running, after the launcher validated it, which is a
;; real host storage failure (no injection hook in the child).
;; Not (find-system-path 'exec-file): under `raco test` that is raco.
(define racket-exe (find-executable-path "racket"))

(define (run-child argv first-command marker rest-commands #:between [between void])
  (define-values (proc out in err) (apply subprocess #f #f #f racket-exe argv))
  (define buffer (open-output-string))
  (define reached (make-semaphore 0))
  (define reader
    (thread (lambda ()
              (define chunk (make-bytes 4096))
              (let loop ()
                ;; read-bytes-avail! returns what is there; read-string would
                ;; wait for 4096 characters. The game's output is ASCII.
                (define n (read-bytes-avail! chunk out))
                (unless (eof-object? n)
                  (write-bytes chunk buffer 0 n)
                  (when (string-contains? (get-output-string buffer) marker)
                    (semaphore-post reached))
                  (loop))))))
  (define errors (make-async-channel))
  (thread (lambda () (async-channel-put errors (port->string err))))
  (dynamic-wind
   void
   (lambda ()
     (write-string first-command in)
     (flush-output in)
     (unless (sync/timeout 120 reached)
       (error 'save-failure-test "child never printed ~s; output: ~a" marker
              (get-output-string buffer)))
     (between)
     (write-string rest-commands in)
     (close-output-port in)
     (unless (sync/timeout 120 proc) (error 'save-failure-test "child timed out"))
     (thread-wait reader)
     (values (subprocess-status proc) (get-output-string buffer) (async-channel-get errors)))
   (lambda ()
     (when (eq? (subprocess-status proc) 'running) (subprocess-kill proc #t))
     (kill-thread reader)
     (close-input-port out)
     (close-input-port err)
     (unless (port-closed? in) (close-output-port in)))))

(define (cli-argv d)
  (list (path->string launcher) "--game-save-dir" (path->string d)
        "--fixed-clock" (number->string epoch) "--no-notice"))
(define (library-argv d)
  (list "-e"
        (format "~s"
                `(begin
                   (require (file ,(path->string library))
                            (file ,(path->string loader-module)))
                   (define failures 0)
                   (define r
                     (run-zork #:game-save-dir ,(path->string d) #:notice? #f
                               #:clock (make-fixed-mdl-clock ,epoch) #:time-zone 'utc
                               #:on-save-failure (lambda (_e) (set! failures (add1 failures)))))
                   (printf "\n[result ~a ~a]\n" (zork-result-kind r) failures)))))
(for ([path (list 'cli 'library)])
  (define d (make-temporary-file "save-failure-process-~a" 'directory))
  (file-or-directory-permissions d #o700)
  (define argv (if (eq? path 'cli) (cli-argv d) (library-argv d)))
  (dynamic-wind
   void
   (lambda ()
     ;; 1. A good save at the north side of the house.
     (define-values (s1 o1 e1) (run-child argv "north\n" north-side "save\nquit\ny\n"))
     (check-equal? s1 0 (format "~a first process: ~a" path e1))
     (check-equal? e1 "")
     (define image-a (load-slot d game-image-slot))
     ;; 2. The directory stops being private while the game runs: the save
     ;;    fails, play continues, and the earlier save is untouched.
     (define-values (s2 o2 e2)
       (run-child argv "north\n" north-side "east\nsave\nscore\nquit\ny\n"
                  #:between (lambda () (file-or-directory-permissions d #o755))))
     (file-or-directory-permissions d #o700)
     (check-regexp-match #rx"Saving\\.\r?\n>\r?\nYour score would be" o2)
     (cond
       [(eq? path 'cli)
        (check-equal? s2 1 e2)
        (check-regexp-match
         (regexp (string-append "^zork: the game was NOT saved: [^\n]+\n" not-saved-text
                                "zork: 1 game save failed during this session; see the messages above\\.\n$"))
         e2)]
       [else
        (check-equal? s2 0 e2)
        (check-regexp-match not-saved-rx e2)
        (check-regexp-match #rx"\\[result quit 1\\]" o2)])
     (check-equal? (load-slot d game-image-slot) image-a)
     ;; 3. A fresh process restores the earlier save.
     (define-values (s3 o3 e3) (run-child argv "restore\n" "Restored." "look\nquit\ny\n"))
     (check-equal? s3 0 e3)
     (check-equal? e3 "")
     (check-true (string-contains? (cadr (string-split o3 "Restored.")) north-side)))
   (lambda () (delete-directory/files d))))
