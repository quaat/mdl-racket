#lang racket/base
;; Local launcher for the unchanged December 1977 Zork (S12, WP4).
;;
;; A thin host wrapper over the session API of mdl/loader.rkt: it creates a
;; FRESH session per call with explicit ports, performs the faithful run.mud
;; path (<FLOAD "77loadall.mud"> then the host top-level loop applying
;; SAVE-IT; ADR-0049/ADR-0050), and returns a structured result. It adds no
;; game behaviour of its own and exposes no MDL evaluator, REPL or network
;; service. With an explicit save directory the host can store game images.
;; The only player input that reaches MDL is the text the
;; game itself reads with READSTRING.
;;
;; This module is the library only (it has no `main` submodule), so opening
;; and running it in DrRacket just defines run-zork; nothing starts and
;; nothing exits. The command line lives in zork/cli.rkt.
;;   (require zork)              ; with the repository as a collection root
;;   (run-zork)                  ; returns a zork-result when the game QUITs
;;                               ; or input ends; never calls `exit`
;;
;; Results (never an exit, never a printed verdict inside run-zork):
;;   (zork-result 'quit '() #f)                    the game's own QUIT (ADR-0054)
;;   (zork-result 'quit-after-mdl-error msgs #f)   QUIT after an MDL ERROR
;;   (zork-result 'input-exhausted '() message)    input ended (D3, ADR-0050)
;; With #:game-save-dir, a game `save` that the host cannot store keeps the
;; session: the launcher says on (current-error-port) that the game was NOT
;; saved, the previous save stays, and #:on-save-failure (default: ignore)
;; receives the exn:fail:save-store (#216, ADR-0070).
;; Everything else propagates unchanged: strict runtime failures (exn:fail,
;; e.g. an unsupported construct), exn:fail:zork-launcher for setup problems
;; (pinned source missing, load not PASS), and exn:break (DrRacket's Stop or
;; Ctrl-C), so a break ends the game without ending the host process.
(require racket/runtime-path racket/string
         "../mdl/loader.rkt" "game-files.rkt" "game-command.rkt")

(provide run-zork
         (struct-out zork-result)
         (struct-out exn:fail:zork-launcher)
         (struct-out exn:fail:zork-launcher:missing-source)
         default-source-root
         launcher-notice
         missing-sources-advice
         check-pinned-files-for-launch!
         exit-code-for)

;; The pinned game directory (scripts/fetch_sources.py, sources.lock.json),
;; resolved relative to this file so the launcher works from any cwd.
(define-runtime-path default-source-root
  "../.cache/upstream/mdlzork/mdlzork_771212/patched_confusion")

(define entry-file "77loadall.mud")
(define entry-function "SAVE-IT")

(struct zork-result (kind mdl-errors message) #:transparent)
(struct exn:fail:zork-launcher exn:fail () #:transparent)
;; The pinned game directory (or its entry file) is absent: a setup problem.
(struct exn:fail:zork-launcher:missing-source exn:fail:zork-launcher () #:transparent)

;; What a player runs when the pinned game sources are missing: the Racket
;; player command (ADR-0069), or the developer path.
(define missing-sources-advice
  "Run `racket -l zork/sources -- fetch` (or `make sources`) in the repository root first.")

(define (launcher-error fmt . args)
  (raise (exn:fail:zork-launcher (apply format (string-append "zork launcher: " fmt) args)
                                 (current-continuation-marks))))
(define (missing-source-error fmt . args)
  (raise (exn:fail:zork-launcher:missing-source
          (apply format (string-append "zork launcher: " fmt) args)
          (current-continuation-marks))))

;; The preview notice. Launcher text, not game output: every line carries the
;; "[launcher]" mark and it is printed before the session is created.
(define launcher-notice
  (string-append
   "[launcher] Preview: this is the unchanged December 1977 Zork source running on\n"
   "[launcher] an MDL-on-Racket runtime (not the original PDP-10 MDL). SAVE only makes\n"
   "[launcher] an in-session record and RESTORE is unsupported; the game never writes\n"
   "[launcher] files. To save and restore, start with --game-save-dir DIR (or call\n"
   "[launcher] run-zork with #:game-save-dir), a private directory (mode 0700).\n"
   "[launcher] A construct the runtime does not support stops the game with an\n"
   "[launcher] error instead of being guessed at. Type `quit` to leave.\n"
   "[launcher] ----------------------------------------------------------------------\n"))

(define game-save-notice
  (string-append
   "[launcher] Preview of December 1977 Zork on the MDL-on-Racket runtime.\n"
   "[launcher] Game save images are enabled. Type `save` to keep your game.\n"
   "[launcher] Start the launcher with this directory again and type `restore`.\n"
   "[launcher] Type `quit` to leave. Unsupported constructs stop the session.\n"
   "[launcher] ----------------------------------------------------------------------\n"))

;; A guard that refuses any file write/delete or network use for the run
;; (the no-file policy of ADR-0055, enforced host-side as defense in depth).
;; Reads (loading the source) are allowed. A refusal raises exn:fail and
;; propagates like any strict failure.
(define (no-write-guard parent)
  (make-security-guard
   parent
   (lambda (who path modes)
     (when (and path (or (memq 'write modes) (memq 'delete modes)))
       (raise (exn:fail:zork-launcher
               (format "zork launcher: refused ~a of ~a during the game (no-file policy)"
                       modes path)
               (current-continuation-marks)))))
   (lambda (who host port mode)
     (raise (exn:fail:zork-launcher
             "zork launcher: refused network access during the game"
             (current-continuation-marks))))))

;; #214 (#234, #235): the 13 game files against their pinned SHA-256 hashes,
;; before a launch prints anything. Raises exn:fail:zork-launcher (not the
;; missing-source subtype) naming the first differing file.
(define (check-pinned-files-for-launch! [root default-source-root])
  (define problem (pinned-game-files-problem root))
  (when problem
    (launcher-error "~a in ~a\nThe game files differ from the pinned sources. Run `racket -l zork/sources` to list the differences; restore the checkout with git, or remove it and run `racket -l zork/sources -- fetch` again."
                    problem root)))

(define (run-zork #:input [in (current-input-port)]
                  #:output [out (current-output-port)]
                  #:source-root [root default-source-root]
                  #:clock [clock real-mdl-clock]
                  #:time-zone [time-zone 'local]
                  #:game-save-dir [game-save-dir #f]
                  #:on-save-failure [on-save-failure void]
                  #:notice? [notice? #t]
                  ;; #f only for a test fixture that is not the pinned game;
                  ;; the command line never passes it.
                  #:verify-pinned-files? [verify-pinned-files? #t])
  (unless (input-port? in) (raise-argument-error 'run-zork "input-port?" in))
  (unless (output-port? out) (raise-argument-error 'run-zork "output-port?" out))
  (unless (path-string? root) (raise-argument-error 'run-zork "path-string?" root))
  (unless (directory-exists? root)
    (missing-source-error
     "the pinned game directory is missing: ~a\n~a" root missing-sources-advice))
  (unless (file-exists? (build-path root entry-file))
    (missing-source-error "~a not found in ~a\n~a" entry-file root missing-sources-advice))
  ;; #214: game files that differ from the pinned ones are refused before
  ;; anything is printed, in every mode (a game save directory already
  ;; refused them, but only after the notice; the plain launcher played them).
  (when verify-pinned-files? (check-pinned-files-for-launch! root))
  ;; #214 Stage C: an unusable game save directory is refused before the
  ;; notice or the game, not after the game has started.
  ;; A non-path value is a programming error, as before (contract).
  (when (and game-save-dir (not (path-string? game-save-dir)))
    (raise-argument-error 'run-zork "(or/c #f path-string?)" game-save-dir))
  (when game-save-dir
    (define problem (game-save-dir-problem game-save-dir root))
    (when problem (launcher-error "~a" problem)))
  (when notice?
    (write-string (if game-save-dir game-save-notice launcher-notice) out)
    (flush-output out))
  (define (run-plain)
   (parameterize ([current-security-guard (no-write-guard (current-security-guard))])
    ;; A fresh session per call: no state is shared between two runs.
    (define session
      (make-mdl-session root #:input-port in #:output-port out
                        #:clock clock #:time-zone time-zone
                        ;; ADR-0055 amendment (#171): help/info read the two
                        ;; pinned, hash-checked files; nothing else.
                        #:read-only-files zork-read-only-files))
    (define report (mdl-session-load! session entry-file))
    (unless (equal? (hash-ref report 'status) "PASS")
      (define failure (hash-ref report 'failure #f))
      (launcher-error "loading ~a did not PASS (status ~a)~a"
                      entry-file (hash-ref report 'status)
                      (if (hash? failure)
                          (format ": ~a at ~a:~a (~a)"
                                  (hash-ref failure 'message (hash-ref failure 'classification #f))
                                  (hash-ref failure 'file #f) (hash-ref failure 'line #f)
                                  (hash-ref failure 'construct #f))
                          "")))
    (mdl-session-run-interactive session entry-function)))
  (with-handlers ([exn:fail:mdl-input-exhausted?
                   (lambda (e) (zork-result 'input-exhausted '() (exn-message e)))])
    (define outcome
      (if game-save-dir
          (game-command-play #:source-root root #:input in #:output out #:clock clock
                             #:time-zone time-zone #:save-dir game-save-dir
                             #:on-save-failure on-save-failure)
          (run-plain)))
    (zork-result (mdl-session-outcome-kind outcome) (mdl-session-outcome-mdl-errors outcome) #f)))

;; Process exit codes of the command line (zork/cli.rkt; only it exits):
;;   0    the game QUIT normally ('quit)
;;   3    the game QUIT after an MDL ERROR ('quit-after-mdl-error)
;;   4    input ended before the game quit (EOF; 'input-exhausted)
;;   1    strict failure (unsupported construct, load failure, ...)
;;   2    usage error or pinned game sources missing
;;   130  interrupted (break / Ctrl-C)
(define (exit-code-for kind)
  (case kind
    [(quit) 0]
    [(quit-after-mdl-error) 3]
    [(input-exhausted) 4]
    [else (raise-argument-error 'exit-code-for "zork-result kind" kind)]))
