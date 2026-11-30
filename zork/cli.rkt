#lang racket/base
;; Command-line entry for the local Zork launcher (S12, WP4).
;;   racket zork/cli.rkt [--fixed-clock EPOCH] [--no-notice]
;;                        [--game-save-dir DIR
;;                         | --save-dir DIR [--resume SLOT] [--save-slot SLOT [--save-after N]]]
;;   racket -l zork/cli -- [options]      (with the repository as a collection root)
;; Plays one fresh session on the process's own stdin/stdout through run-zork
;; (zork/main.rkt) and maps the result to the process exit code; this is the
;; only place that calls `exit`.
;;   0    the game QUIT normally ('quit)
;;   3    the game QUIT after an MDL ERROR ('quit-after-mdl-error)
;;   4    input ended before the game quit (EOF; 'input-exhausted)
;;   1    strict failure (unsupported construct, load not PASS, ...) - message on stderr;
;;        also after a session in which a game `save` could not be stored
;;        (#216, ADR-0070; each failure is reported when it happens)
;;   2    usage error, or the pinned game sources are missing (run
;;        `racket -l zork/sources -- fetch`); an unusable --game-save-dir is a
;;        usage error reported before the notice and the game (#214 Stage C)
;;   130  interrupted (break / Ctrl-C)
;; --fixed-clock EPOCH runs on a fixed session clock at EPOCH seconds with zone
;; UTC (ADR-0052) for reproducible transcripts; the default is the real clock
;; and the host's local zone.
(require racket/cmdline racket/string racket/path "main.rkt" "persistence.rkt" "save-store.rkt"
         "game-command.rkt" "../mdl/loader.rkt" "../mdl/replay.rkt")

(module+ main
  (define fixed-epoch #f)
  (define notice? #t)
  (define save-dir #f)
  (define game-save-dir #f)
  (define save-slot #f)
  (define resume-slot #f)
  (define save-after 0)
  (define save-after-given? #f)
  (define (usage-exit msg)
    (eprintf "zork: ~a\n" msg)
    (exit 2))
  (define missing-sources-usage
    "pinned game sources are missing; run `racket -l zork/sources -- fetch` (or `make sources`)")
  ;; command-line's own messages already start with the program name.
  (with-handlers ([exn:fail? (lambda (e) (usage-exit (regexp-replace #rx"^zork: "
                                                                     (exn-message e) "")))])
    (command-line
     #:program "zork"
     #:once-each
     [("--fixed-clock") epoch
                        "Use a fixed session clock at EPOCH seconds (UTC) for reproducible runs"
                        (define n (string->number epoch))
                        (unless (exact-integer? n)
                          (usage-exit (format "--fixed-clock expects integer seconds, got ~s" epoch)))
                        (set! fixed-epoch n)]
     [("--no-notice") "Do not print the launcher preview notice"
                      (set! notice? #f)]
     [("--save-dir") dir "Host-owned directory containing save slots"
                     (set! save-dir dir)]
     [("--game-save-dir") dir "Enable game SAVE and RESTORE using this private directory"
                          (set! game-save-dir dir)]
     [("--save-slot") slot "Write SLOT at RDCOM prompt number N (default 0)"
                       (set! save-slot slot)]
     [("--save-after") n "Save at eligible RDCOM command prompt N (default 0)"
                        (define parsed (string->number n))
                        (unless (exact-nonnegative-integer? parsed)
                          (usage-exit (format "--save-after expects a nonnegative integer, got ~s" n)))
                        (set! save-after parsed)
                        (set! save-after-given? #t)]
     [("--resume") slot "Resume SLOT in a fresh process"
                    (set! resume-slot slot)]))
  (when (and save-after-given? (not save-slot)) (usage-exit "--save-after requires --save-slot"))
  (when (and game-save-dir (or save-dir save-slot resume-slot))
    (usage-exit "--game-save-dir is separate from host checkpoint options"))
  (when (and (or save-slot resume-slot) (not save-dir))
    (usage-exit "--save-slot and --resume require --save-dir"))
  (when (and save-dir (not (or save-slot resume-slot)))
    (usage-exit "--save-dir requires --save-slot or --resume"))
  (when save-dir
    (with-handlers ([exn:fail? (lambda (e) (usage-exit (exn-message e)))])
      (when save-slot (slot-path save-dir save-slot))
      (when resume-slot (slot-path save-dir resume-slot))
      (unless (directory-exists? save-dir)
        (usage-exit (format "save directory does not exist: ~a" save-dir)))
      ;; Before the upstream root is resolved: normalize-path raises on a
      ;; missing directory, and this message says what to do about it.
      (unless (file-exists? (build-path zork-default-source-root "77loadall.mud"))
        (usage-exit missing-sources-usage))
      ;; normalize-path makes the path complete and resolves every symbolic
      ;; link against the link's own directory. (An earlier version spliced
      ;; resolve-path's result in directly; for a relative link that named a
      ;; directory relative to the current directory instead, so the upstream
      ;; exclusion could be bypassed and the slot written elsewhere.)
      (define (resolved p) (path->string (normalize-path p)))
      (define upstream (resolved (build-path zork-default-source-root 'up 'up 'up)))
      (define selected (resolved save-dir))
      (when (or (equal? selected (regexp-replace #rx"/+$" upstream ""))
                (string-prefix? selected (string-append (regexp-replace #rx"/+$" upstream "") "/")))
        (usage-exit "save directory must be outside .cache/upstream"))
      (when (memq 'up (explode-path save-dir))
        (usage-exit "save directory may not contain a parent path segment (..)"))
      (unless (= (bitwise-and (file-or-directory-permissions save-dir 'bits) #o777) #o700)
        (usage-exit "save directory must be private (mode 0700)"))
      ;; Use the physical directory checked above for every later operation;
      ;; a symlink in the caller's path cannot be retargeted between preflight
      ;; and a prompt callback.
      (set! save-dir selected)))
  ;; #214 Stage C: the game save directory gets the checks game-command-play
  ;; makes when it starts, here, before the notice and the game (exit 2).
  (when game-save-dir
    (unless (file-exists? (build-path zork-default-source-root "77loadall.mud"))
      (usage-exit missing-sources-usage))
    (define problem (game-save-dir-problem game-save-dir zork-default-source-root))
    (when problem (usage-exit problem)))
  ;; #235: host checkpoints do not go through run-zork, so they check the
  ;; pinned game files here, before the notice, as run-zork does (exit 1).
  (when (or save-slot resume-slot)
    (with-handlers ([exn:fail:zork-launcher?
                     (lambda (e) (eprintf "~a\n" (exn-message e)) (exit 1))])
      (check-pinned-files-for-launch! zork-default-source-root)))
  ;; Read and validate a resumed image before printing a notice or creating a
  ;; session. replay-restore validates again at its own API boundary.
  (define checkpoint
    (and resume-slot
         (with-handlers ([exn:fail? (lambda (e) (eprintf "zork: strict failure: ~a\n" (exn-message e))
                                             (exit 1))])
           (define bs (load-slot save-dir resume-slot))
           (replay-validate-checkpoint zork-replay-profile bs
                                       #:source-root zork-default-source-root)
           bs)))
  (define host-guard (current-security-guard))
  (define saved? #f)
  (define game-save-failures 0)
  (define eligible-prompts 0)
  (define (save-at-prompt p)
    (unless (replay-prompt-refusal p)
      (define prompt-number eligible-prompts)
      (set! eligible-prompts (add1 eligible-prompts))
      (when (and (not saved?) (= prompt-number save-after))
        (with-handlers ([exn:fail?
                         (lambda (e)
                           (eprintf "zork: save failed for slot ~a: ~a\n" save-slot (exn-message e))
                           (raise e))])
          (save-slot! save-dir save-slot (replay-prompt-checkpoint p) #:host-guard host-guard)
          (set! saved? #t)
          (eprintf "zork: saved slot ~a at command prompt ~a\n" save-slot prompt-number)))))
  (define code
    (with-handlers ([exn:break? (lambda (e) (eprintf "\nzork: interrupted\n") 130)]
                    [exn:fail:zork-launcher?
                     (lambda (e)
                       (eprintf "~a\n" (exn-message e))
                       (if (exn:fail:zork-launcher:missing-source? e) 2 1))]
                    [exn:fail?
                     (lambda (e)
                       (eprintf "zork: strict failure: ~a\n" (exn-message e))
                       ;; Without --game-save-dir the game's RESTORE is the
                       ;; strict ADR-0048 failure; say how to enable it.
                       (when (and (not game-save-dir) (not save-dir)
                                  (regexp-match? #rx"^RESTORE: restoring a saved image is not supported"
                                                 (exn-message e)))
                         (eprintf (string-append
                                   "zork: to save and restore games, start the launcher with "
                                   "--game-save-dir DIR (a private directory, mode 0700).\n")))
                       1)])
      (when (and notice? save-dir)
        (write-string
         (string-append "[launcher] Preview: host checkpoint slots are enabled. The game's SAVE\n"
                        "[launcher] remains an in-session record and its RESTORE is unsupported.\n")
         (current-output-port)))
      (define result
        (cond
          [resume-slot
           (zork-restore checkpoint #:input (current-input-port) #:output (current-output-port)
                         #:wall-clock (if fixed-epoch (make-fixed-mdl-clock fixed-epoch) real-mdl-clock)
                         #:on-prompt (and save-slot save-at-prompt)
                         #:on-restored
                         (lambda (_session)
                           (write-string ">" (current-output-port))
                           (flush-output (current-output-port))))]
          [save-slot
           (zork-record #:input (current-input-port) #:output (current-output-port)
                        #:clock (if fixed-epoch (make-fixed-mdl-clock fixed-epoch) real-mdl-clock)
                        #:boot-clock (if fixed-epoch "fixed" "real")
                        #:time-zone (if fixed-epoch 'utc 'local)
                        #:on-prompt save-at-prompt)]
          [else
           (run-zork #:input (current-input-port) #:output (current-output-port)
                     #:clock (if fixed-epoch (make-fixed-mdl-clock fixed-epoch) real-mdl-clock)
                     #:time-zone (if fixed-epoch 'utc 'local)
                     #:game-save-dir game-save-dir
                     #:on-save-failure
                     (lambda (_e) (set! game-save-failures (add1 game-save-failures)))
                     #:notice? notice?)]))
      (flush-output (current-output-port))
      (when (replay-result? result)
        (when (pair? (replay-result-host-errors result))
          (raise (car (replay-result-host-errors result))))
        (when (and save-slot (not saved?))
          (error 'zork "save prompt number ~a was never reached" save-after)))
      (define kind (if (replay-result? result) (replay-result-kind result) (zork-result-kind result)))
      (define mdl-errors (if (replay-result? result)
                             (replay-result-mdl-errors result) (zork-result-mdl-errors result)))
      (case kind
        [(quit-after-mdl-error)
         (eprintf "zork: the game quit after MDL error(s): ~a\n"
                  (string-join (map (lambda (m) (format "~a" m)) mdl-errors)
                               "; "))]
        [(input-exhausted)
         (eprintf "\nzork: input ended (EOF) before the game quit\n")])
      (cond
        [(positive? game-save-failures)
         (eprintf "zork: ~a game save~a failed during this session; see the messages above.\n"
                  game-save-failures (if (= game-save-failures 1) "" "s"))
         1]
        [else (exit-code-for kind)])))
  (flush-output (current-output-port))
  (exit code))
