#lang racket/base
;; #214 Stage C: launcher usability before and around play.
;;
;; - A missing, non-private, `..`-containing or upstream `--game-save-dir`
;;   is a usage error (exit 2) reported before the notice or the game, not a
;;   strict failure after the notice (exit 1). run-zork #:game-save-dir
;;   refuses the same directories before printing anything.
;; - The missing-sources messages name the player command
;;   `racket -l zork/sources -- fetch` (ADR-0069) and still `make sources`.
;; - Without --game-save-dir, `restore` stays the strict ADR-0048 failure
;;   (exit 1, tests/launcher_test.rkt), and the launcher adds how to enable
;;   saving and restoring. The plain notice says so before play too.
;; Nothing here writes under .cache/upstream; the upstream case only names
;; the pinned game directory.
(require rackunit racket/runtime-path racket/port racket/string racket/file
         compiler/find-exe
         "../zork/main.rkt" "../mdl/loader.rkt")

(define-runtime-path launcher-file "../zork/cli.rkt")
(unless (directory-exists? default-source-root)
  (error 'launcher-usability-test "pinned source missing: ~a (run `make sources`)"
         default-source-root))
(define racket-exe (find-exe))
(define epoch "250776000")

(define (run-cli stdin-text . args)
  (define-values (proc out in err)
    (apply subprocess #f #f #f racket-exe (path->string launcher-file) args))
  (define out-text #f)
  (define err-text #f)
  (define readers
    (list (thread (lambda () (set! out-text (port->string out))))
          (thread (lambda () (set! err-text (port->string err))))))
  ;; A child refused at startup may exit before reading its input.
  (with-handlers ([exn:fail:filesystem? void])
    (write-string stdin-text in)
    (close-output-port in))
  (unless (sync/timeout 300 proc)
    (subprocess-kill proc #t)
    (fail (format "cli ~s: no exit within 300 s" args)))
  (for-each thread-wait readers)
  (close-input-port out)
  (close-input-port err)
  (values (subprocess-status proc) out-text err-text))

(define work (make-temporary-file "zork-launcher-usability-~a" 'directory))
(file-or-directory-permissions work #o700)
(define missing (build-path work "absent"))
(define open-dir (build-path work "open"))
(make-directory open-dir)
(file-or-directory-permissions open-dir #o755)
(define private-dir (build-path work "private"))
(make-directory private-dir)
(file-or-directory-permissions private-dir #o700)
(define dotdot (string-append (path->string private-dir) "/../private"))
;; The pinned game directory, without the runtime path's `zork/..`.
(define upstream-game-dir (simplify-path default-source-root #f))

(dynamic-wind
 void
 (lambda ()
   ;; --- 1. a bad --game-save-dir is a usage error before any output ----------
   (for ([c (list (list missing #rx"game save directory does not exist")
                  (list open-dir #rx"game save directory must be private \\(mode 0700\\)")
                  (list dotdot #rx"game save directory may not contain \\.\\.")
                  (list upstream-game-dir
                        #rx"game save directory must be outside \\.cache/upstream"))])
     (define dir (if (path? (car c)) (path->string (car c)) (car c)))
     (define-values (status out err)
       (run-cli "quit\ny\n" "--game-save-dir" dir "--fixed-clock" epoch))
     (check-equal? status 2 (format "~a: ~a" dir err))
     (check-equal? out "" dir)                        ; no notice, no game
     (check-regexp-match (cadr c) err)
     (check-true (string-prefix? err "zork: ") err)
     (check-false (regexp-match? #rx"strict failure" err) err))
   ;; Nothing was created in the refused directories.
   (check-false (directory-exists? missing))
   (check-equal? (directory-list open-dir) '())
   (check-equal? (directory-list private-dir) '())          ; the `..` case
   (check-false (file-exists? (build-path upstream-game-dir "zork-game.save")))
   ;; An empty path is a one-line usage error too.
   (let-values ([(status out err) (run-cli "" "--game-save-dir" "" "--fixed-clock" epoch)])
     (check-equal? status 2 err)
     (check-equal? out "")
     (check-equal? err "zork: game save directory must be a non-empty path\n"))

   ;; --- 2. run-zork refuses the same directories before printing -------------
   (for ([dir (list missing open-dir dotdot upstream-game-dir)])
     (define out (open-output-string))
     (check-exn (lambda (e) (and (exn:fail:zork-launcher? e)
                                 (not (exn:fail:zork-launcher:missing-source? e))
                                 (regexp-match? #rx"^zork launcher: game save directory"
                                                (exn-message e))))
                (lambda () (run-zork #:input (open-input-string "quit\ny\n") #:output out
                                     #:game-save-dir dir))
                (format "~a" dir))
     (check-equal? (get-output-string out) "" (format "~a" dir)))
   ;; A non-path value stays a contract error of run-zork.
   (check-exn exn:fail:contract?
              (lambda () (run-zork #:input (open-input-string "") #:output (open-output-string)
                                   #:game-save-dir 5)))

   ;; --- 3. missing sources name the player fetch command ---------------------
   (check-exn (lambda (e) (and (exn:fail:zork-launcher:missing-source? e)
                               (regexp-match? #rx"racket -l zork/sources -- fetch" (exn-message e))
                               (regexp-match? #rx"make sources" (exn-message e))))
              (lambda () (run-zork #:input (open-input-string "") #:output (open-output-string)
                                   #:source-root missing)))
   ;; Checked before the save directory: a missing source is still exit 2's
   ;; missing-source case, whatever the directory.
   (check-exn exn:fail:zork-launcher:missing-source?
              (lambda () (run-zork #:input (open-input-string "") #:output (open-output-string)
                                   #:source-root missing #:game-save-dir open-dir)))

   ;; --- 4. the plain notice says how to enable save and restore --------------
   (check-regexp-match #rx"RESTORE is unsupported" launcher-notice)
   (check-regexp-match #rx"--game-save-dir" launcher-notice)
   (for ([line (in-list (string-split launcher-notice "\n"))])
     (check-true (string-prefix? line "[launcher] ") line))

   ;; --- 5. `restore` without --game-save-dir: strict, plus the hint ----------
   (define-values (status out err)
     (run-cli "north\nrestore\nquit\ny\n" "--fixed-clock" epoch "--no-notice"))
   (check-equal? status 1 err)
   (check-regexp-match #rx"strict failure: RESTORE: restoring a saved image is not supported" err)
   (check-regexp-match #rx"zork: to save and restore games, start the launcher with --game-save-dir DIR"
                       err)
   (check-false (regexp-match? #rx"Do you wish to leave" out))

;; --- 5b. modified game files are refused before any output (both modes) ---
   ;; A copy of the pinned game directory with one file changed: run-zork
   ;; checks the 13 pinned SHA-256 hashes before the notice, with or without a
   ;; save directory (the guide found that the plain launcher did not).
   (define edited-root (build-path work "edited-game"))
   (copy-directory/files upstream-game-dir edited-root)
   (with-output-to-file (build-path edited-root "77np.mud") #:exists 'append
     (lambda () (write-string ";")))
   (for ([dir (list #f private-dir)])
     (define out (open-output-string))
     (check-exn (lambda (e) (and (exn:fail:zork-launcher? e)
                                 (not (exn:fail:zork-launcher:missing-source? e))
                                 (regexp-match? #rx"pinned game file hash mismatch: 77np.mud"
                                                (exn-message e))
                                 (regexp-match? #rx"racket -l zork/sources" (exn-message e))))
                (lambda () (run-zork #:input (open-input-string "quit\ny\n") #:output out
                                     #:source-root edited-root #:game-save-dir dir))
                (format "save dir ~a" dir))
     (check-equal? (get-output-string out) "" (format "save dir ~a" dir)))
   (check-equal? (directory-list private-dir) '())
   ;; The unchanged copy plays.
   (define pristine-root (build-path work "pristine-game"))
   (copy-directory/files upstream-game-dir pristine-root)
   (check-equal? (zork-result-kind
                  (run-zork #:input (open-input-string "quit\ny\n") #:output (open-output-string)
                            #:source-root pristine-root #:notice? #f
                            #:clock (make-fixed-mdl-clock 250776000) #:time-zone 'utc))
                 'quit)

   ;; --- 5c. an unknown option is reported once, as a usage error ----------------
   (let-values ([(status out err) (run-cli "" "--bogus")])
     (check-equal? status 2)
     (check-equal? out "")
     (check-regexp-match #rx"^zork: unknown switch: --bogus" err)
     (check-false (regexp-match? #rx"zork: zork:" err) err))

   ;; --- 6. a valid private directory still plays (and is not refused) --------
   (define-values (ok-status ok-out ok-err)
     (run-cli "quit\ny\n" "--game-save-dir" (path->string private-dir)
              "--fixed-clock" epoch "--no-notice"))
   (check-equal? ok-status 0 ok-err)
   (check-equal? ok-err "")
   (check-regexp-match #rx"Do you wish to leave the game\\?" ok-out))
 (lambda ()
   (file-or-directory-permissions open-dir #o700)
   (delete-directory/files work)))
