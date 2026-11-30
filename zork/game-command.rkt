#lang racket/base
;; Pinned December 1977 game's SAVE-call image, owned by the host. This
;; module records, reconstructs and activates images at the SAVE call.
;; MDL never receives a host path or write capability.
(require racket/list racket/path racket/port racket/string racket/runtime-path file/sha1
         "../mdl/loader.rkt" "../mdl/replay.rkt"
         "../mdl/runtime/clock.rkt" "../mdl/runtime/random36.rkt"
         "persistence.rkt" "game-files.rkt" "save-store.rkt"
         "pinned-game-manifest.rkt" "game-history.rkt")

(provide game-command-record-run game-image-validate game-image-profile
         game-image-reconstruct game-command-play
         game-image-slot game-save-dir-problem pinned-game-files-problem)

(define game-image-slot "zork-game")
(define game-file-spec "<SAVEFILE>ZORK.SAVE")
(define-runtime-path repository-upstream "../.cache/upstream")
(define game-image-profile
  (struct-copy replay-profile zork-replay-profile
               [name "zork-1977-game-save-call/v1"]))

(define (game-image-validate bs #:source-root [root zork-default-source-root])
  (define-values (doc _joins) (validate-history bs root))
  doc)

(define (validate-history bs root)
  (check-pinned-game-files! root)
  (define-values (base joins)
    (with-handlers ([exn:fail? (lambda (e) (refuse-image "~a" (exn-message e)))])
      (game-history-unpack bs)))
  (values (replay-validate-checkpoint game-image-profile base #:source-root root) joins))

(define (limit name) (hash-ref replay-limits name))
(define (sha256-hex bs) (bytes->hex-string (sha256-bytes (open-input-bytes bs))))
(define (file-sha256 root rel)
  (call-with-input-file (build-path root rel)
    (lambda (in) (bytes->hex-string (sha256-bytes in)))))
(define (manifest-hash files) (sha256-hex (canonical-json-bytes files)))
(define (current-game-files root)
  (for/list ([rel (in-list (replay-profile-files game-image-profile))])
    (list rel (file-sha256 root rel))))
(define (check-pinned-game-files! root)
  (unless (and (equal? (replay-profile-files game-image-profile)
                       (map car pinned-game-files))
               (equal? (hash-ref (zork-upstream) 'mdlzork) pinned-game-commit))
    (error 'game-command-record-run "pinned game profile or source lock changed"))
  (define actual (current-game-files root))
  (unless (equal? actual pinned-game-files)
    (define differing
      (for/list ([a (in-list actual)] [b (in-list pinned-game-files)]
                 #:unless (equal? a b))
        (car a)))
    (error 'game-command-record-run "pinned game file hash mismatch: ~a"
           (string-join differing ", ")))
  actual)

(define (verify-game-source! name bs)
  (define expected (assoc name pinned-game-files))
  (unless (and expected (equal? (cadr expected) (sha256-hex bs)))
    (error 'game-command-record-run "pinned game file hash mismatch: ~a" name)))

(define (private-game-dir dir root
                          [fail* (lambda (fmt . args)
                                   (apply error 'game-command-record-run fmt args))]
                          #:label [label "save directory"])
  ;; FAIL* must raise; if it ever returns, the check still fails strictly.
  (define (fail . args)
    (apply fail* args)
    (error 'private-game-dir "failure procedure returned"))
  (unless (path-string? dir)
    (raise-argument-error 'game-command-record-run "path-string?" dir))
  (when (memq 'up (explode-path dir))
    (error 'game-command-record-run "~a may not contain .." label))
  (unless (directory-exists? dir)
    (fail "~a does not exist: ~a" label dir))
  (define physical (normalize-path dir))
  (define (within? path parent)
    (define relative (find-relative-path (normalize-path parent) path #:more-than-root? #f))
    (or (equal? (explode-path path) (explode-path (normalize-path parent)))
        (and (relative-path? relative) (not (memq 'up (explode-path relative))))))
  (when (or (and (directory-exists? repository-upstream)
                 (within? physical repository-upstream))
            (within? physical root))
    ;; Confinement stays strict even at save time: a directory that now
    ;; resolves into the upstream tree is tampering, not a storage failure
    ;; (#216 review).
    (error 'game-command-record-run "~a must be outside .cache/upstream" label))
  (unless (= (bitwise-and (file-or-directory-permissions physical 'bits) #o777) #o700)
    (fail "~a must be private (mode 0700)" label))
  physical)

;; #214: the launcher checks the 13 pinned game files (SHA-256, the same
;; check every game-save image makes) before it prints anything, with or
;; without a save directory. #f when they match, otherwise a one-line problem.
(define (pinned-game-files-problem [root zork-default-source-root])
  (with-handlers ([exn:fail?
                   (lambda (e)
                     (regexp-replace #rx"^game-command-record-run: " (exn-message e) ""))])
    (check-pinned-game-files! root)
    #f))

;; #214 Stage C: the launchers check a game save directory before they print
;; anything, with the checks game-command-play itself makes when it starts
;; (and still makes). #f for a usable directory, otherwise a problem that
;; starts with "game save directory". Any failure counts as a problem.
(define (game-save-dir-problem dir [root zork-default-source-root])
  (cond
    [(not (path-string? dir)) "game save directory must be a non-empty path"]
    [else
     (with-handlers ([exn:fail?
                      (lambda (e)
                        (define m (regexp-replace #rx"^game-command-record-run: "
                                                  (exn-message e) ""))
                        (if (regexp-match? #rx"^game save directory" m)
                            m
                            (string-append "game save directory: " m)))])
       (private-game-dir dir root #:label "game save directory")
       #f)]))

(define (no-write-guard parent)
  (make-security-guard
   parent
   (lambda (_who path modes)
     (when (and path (or (memq 'write modes) (memq 'delete modes)))
       (error 'game-command-record-run "game attempted a file write or delete: ~a" path)))
   (lambda (_who _host _port _mode)
     (error 'game-command-record-run "game attempted network access"))))

(define (capture-output out capture)
  (define max-output (* 4 (limit 'bytes)))
  (make-output-port
   'game-command-output always-evt
   (lambda (bs start end _non-block? _breakable?)
     (when (> (+ (file-position capture) (- end start)) max-output)
       (error 'game-command-record-run "transcript prefix exceeds ~a bytes" max-output))
     (write-bytes bs capture start end)
     (if (= start end) (flush-output out) (write-bytes bs out start end))
     (- end start))
   void))

(define (load-game! session)
  (define report (mdl-session-load! session (replay-profile-entry-file game-image-profile)))
  (unless (equal? (hash-ref report 'status) "PASS")
    (error 'game-command "loading pinned game failed: ~s" (hash-ref report 'failure)))
  (define loaded
    (remove-duplicates
     (for/list ([event (in-list (hash-ref report 'events))]) (hash-ref event 'file))))
  (unless (equal? loaded (replay-profile-files game-image-profile))
    (error 'game-command "loaded file sequence differs from pinned profile"))
  (mdl-session-global session "DO-SAVE"))

(define (patched-call? session name definition caller file-spec)
  (and caller (eq? caller (mdl-session-find-atom session name))
       (begin
         (unless (and (eq? (mdl-session-global session name) definition)
                      (string=? file-spec game-file-spec))
           (error 'game-command "patched ~a definition or file-spec changed" name))
         #t)))

(define (save-call-snapshot session capture completed observations time-zone)
  (define rng-before (mdl-session-random-snapshot session))
  (define ledger-before (mdl-session-storage-stats session))
  (define state ((replay-profile-state game-image-profile) session))
  (define moves ((replay-profile-moves game-image-profile) session))
  (define rng-after (mdl-session-random-snapshot session))
  (unless (and (equal? (random36-state-words rng-before) (random36-state-words rng-after))
               (= (random36-state-draws rng-before) (random36-state-draws rng-after))
               (equal? ledger-before (mdl-session-storage-stats session)))
    (error 'game-command "state verification perturbed RNG or storage"))
  (define transcript (get-output-bytes capture))
  (values
   (hasheq 'input_units completed 'observations (length observations)
           'moves moves 'state state
           'state_sha256 (sha256-hex (canonical-json-bytes state))
           'transcript_bytes (bytes-length transcript)
           'transcript_sha256 (sha256-hex transcript))
   (hasheq 'version replay-rng-version 'algorithm replay-rng-algorithm
           'state (random36-state-words rng-after) 'draws (random36-state-draws rng-after)
           'seed ((replay-profile-seed game-image-profile) observations time-zone))))

(define (serialize-image session capture input clock-data time-zone clock-provenance runtime joins)
  (unless (and (pair? input) (not (equal? (second (last input)) "eof")))
    (error 'SAVE "the game image requires a command before terminal EOF"))
  (define-values (verification rng)
    (save-call-snapshot session capture (length input) clock-data time-zone))
  (define doc
    (hasheq
     'format replay-checkpoint-format
     'profile (replay-profile-name game-image-profile)
     'rng rng
     'source (hasheq 'upstream ((replay-profile-upstream game-image-profile))
                     'entry_file (replay-profile-entry-file game-image-profile)
                     'entry_function (replay-profile-entry-function game-image-profile)
                     'files pinned-game-files 'manifest_sha256 (manifest-hash pinned-game-files))
     'runtime (hasheq 'commit runtime 'racket (format "Racket ~a (~a)" (version) (system-type 'vm)))
     'clock clock-provenance
     'observations (for/list ([o (in-list clock-data)])
                     (list (clock-observation-seconds o) (clock-observation-micros o)
                           (clock-observation-turn o)))
     'input input
     'verification verification))
  (game-history-pack doc joins))

(define (write-image! image root dir guard)
  (when (> (bytes-length image) (limit 'bytes))
    (error 'SAVE "game image exceeds ~a bytes" (limit 'bytes)))
  (game-image-validate image #:source-root root)
  ;; The save directory is checked again at every save: if it has gone, or
  ;; is no longer private or confined, that is a storage failure and nothing
  ;; is written (#216, ADR-0070). The size limit and the image check above
  ;; stay strict.
  (define (storage-failure fmt . args)
    (raise (exn:fail:save-store (apply format (string-append "SAVE: " fmt) args)
                                (current-continuation-marks) 'before-replace)))
  (define physical
    (with-handlers ([exn:fail:filesystem?
                     (lambda (e) (storage-failure "~a" (exn-message e)))])
      (private-game-dir dir root storage-failure)))
  (save-slot! physical game-image-slot image #:host-guard guard))

;; #216 / ADR-0070: the persist procedure of an interactive game. A
;; recoverable storage failure is reported on ERROR-PORT, passed to
;; ON-FAILURE, and returned to SAVE as mdl-save-not-written; the session
;; goes on. Every other failure propagates (strict).
(define (make-reporting-persist root dir guard error-port on-failure)
  (lambda (image)
    (with-handlers ([exn:fail:save-store?
                     (lambda (e)
                       (fprintf error-port
                                (if (eq? (exn:fail:save-store-phase e) 'after-replace)
                                    (string-append
                                     "zork: your game was saved, but the save could not be confirmed on disk: ~a\n"
                                     "zork: after a system crash, `restore` may bring back your previous save; try `save` again.\n")
                                    (string-append
                                     "zork: the game was NOT saved: ~a\n"
                                     "zork: ignore the game's \"Saving.\" message; your earlier save, if any, was not replaced. You can keep playing and try `save` again.\n"))
                                (exn-message e))
                       (flush-output error-port)
                       (on-failure e)
                       mdl-save-not-written)])
      (write-image! image root dir guard))))

(define (bounded-clock source [initial-count 0])
  (define reads initial-count)
  (make-mdl-clock
   (lambda ()
     (when (>= reads (limit 'observations))
       (error 'game-command "clock history exceeds the replay limit"))
     (set! reads (add1 reads))
     (mdl-clock-now source))
   #:live? (mdl-clock-live? source)))

(define (make-input-history initial-newest)
  (define newest initial-newest)
  (define (unit-bytes unit) (bytes-length (string->bytes/utf-8 (first unit))))
  (define bytes (for/sum ([unit (in-list newest)]) (unit-bytes unit)))
  (define count (length newest))
  (values
   (lambda (unit)
     (define size (unit-bytes unit))
     (when (or (>= count (limit 'input-units)) (> (string-length (first unit)) (limit 'string-chars))
               (> (+ bytes size) (limit 'bytes)))
       (error 'game-command "input history exceeds the replay limit"))
     (set! bytes (+ bytes size))
     (set! newest (cons unit newest))
     (set! count (add1 count)))
   (lambda () (reverse newest))
   (lambda () count)))

(define (read-unit info)
  (list (hash-ref info 'raw) (symbol->string (hash-ref info 'reason))))

(define (initial-seed clock time-zone)
  (hash-ref ((replay-profile-seed game-image-profile) (mdl-clock-observations clock) time-zone)
            'dskdate))

(define (record-run #:source-root [root zork-default-source-root]
                                 #:input [in (current-input-port)]
                                 #:output [out (current-output-port)]
                                 #:clock [source real-mdl-clock]
                                 #:time-zone [time-zone 'local]
                                 #:save-dir dir
                                 #:runtime-commit [runtime-commit "unknown"]
                                 #:restore [restore #f]
                                 #:persist [persist #f])
  (unless (input-port? in) (raise-argument-error 'game-command-record-run "input-port?" in))
  (unless (output-port? out) (raise-argument-error 'game-command-record-run "output-port?" out))
  (unless (mdl-clock? source) (raise-argument-error 'game-command-record-run "mdl-clock?" source))
  (unless (mdl-time-zone? time-zone)
    (raise-argument-error 'game-command-record-run "(or/c 'local 'utc)" time-zone))
  (define physical-dir (private-game-dir dir root))
  (check-pinned-game-files! root)
  (define host-guard (current-security-guard))
  (define capture (open-output-bytes))
  (define-values (record-unit! inputs input-count) (make-input-history '()))
  (define clock (make-recording-mdl-clock (bounded-clock source) #:turn input-count))
  (define clock-provenance (hasheq 'time_zone (symbol->string time-zone)
                                   'boot_clock (if (eq? source real-mdl-clock) "real" "host")))
  (define session #f)
  (define patched-save #f)
  (define patched-restore #f)

  (define (input-observer kind info)
    (when (eq? kind 'complete)
      (record-unit! (read-unit info))))

  (define (save-observer caller file-spec)
    (when (patched-call? session "DO-SAVE" patched-save caller file-spec)
      (define image (serialize-image session capture (inputs) (mdl-clock-observations clock)
                                     time-zone clock-provenance runtime-commit '()))
      (if persist
          (persist image)
          (write-image! image root physical-dir host-guard))))

  (parameterize ([current-security-guard (no-write-guard host-guard)])
    (set! session
          (make-mdl-session root #:input-port in #:output-port (capture-output out capture)
                            #:clock clock #:time-zone time-zone
                            #:input-observer input-observer
                            #:save-observer save-observer
                            #:restore-observer
                            (and restore
                                 (lambda (caller file-spec)
                                   (unless (patched-call? session "DO-RESTORE" patched-restore caller file-spec)
                                     (error 'RESTORE "unsupported RESTORE caller"))
                                   (restore session (initial-seed clock time-zone))))
                            #:source-verifier verify-game-source!
                            #:read-only-files zork-read-only-files))
    (set! patched-save (load-game! session))
    (set! patched-restore (mdl-session-global session "DO-RESTORE"))
    (mdl-session-run-interactive session (replay-profile-entry-function game-image-profile))))

(define (game-command-record-run #:source-root [root zork-default-source-root]
                                 #:input [in (current-input-port)]
                                 #:output [out (current-output-port)]
                                 #:clock [source real-mdl-clock]
                                 #:time-zone [time-zone 'local]
                                 #:save-dir dir
                                 #:runtime-commit [runtime-commit "unknown"])
  (record-run #:source-root root #:input in #:output out #:clock source
              #:time-zone time-zone #:save-dir dir #:runtime-commit runtime-commit))

;; A private raised value passes through MDL's host loop unchanged. Catch it
;; only outside the replaying session, after its dynamic frames have unwound.
(struct verified-save (verification resume!))
(struct continue-replay (join))
(struct exn:fail:game-image exn:fail ())

(define (refuse-image format-string . args)
  (raise (exn:fail:game-image
          (apply format (string-append "game-image-reconstruct: " format-string) args)
          (current-continuation-marks))))

(define (reconstruct image root #:live-input [live-in #f]
                     #:live-output [live-out #f] #:restore [restore #f] #:persist [persist #f])
  (define-values (doc joins) (validate-history image root))
  (define pending-joins joins)
  (define expected (hash-ref doc 'verification))
  (define units (hash-ref doc 'input))
  (unless (and (pair? units) (not (equal? (second (last units)) "eof")))
    (refuse-image "no live continuation at terminal EOF"))
  (define replay-input (open-input-string (apply string-append (map car units))))
  (define live? #f)
  (define input
    (make-input-port
     'game-image-input
     (lambda (buf)
       (define source (if live? live-in replay-input))
       ;; Leave future live commands on the host port if this session is
       ;; replaced by a later RESTORE.
       (define got (read-bytes-avail!* buf source 0 1))
       (if (eqv? got 0) (wrap-evt source (lambda (_) 0)) got))
     #f void))
  (define observations (map (lambda (triple) (apply clock-observation triple))
                            (hash-ref doc 'observations)))
  (define clock-provenance (hash-ref doc 'clock))
  (define time-zone (string->symbol (hash-ref clock-provenance 'time_zone)))
  (define capture (open-output-bytes))
  (define replay-output (capture-output (open-output-nowhere) capture))
  (define live-capture (and live-out (capture-output live-out capture)))
  (define output
    (make-output-port
     'game-image-output always-evt
     (lambda (bs start end _non-block? _breakable?)
       (define out (if live? live-capture replay-output))
       (if (= start end) (flush-output out) (write-bytes bs out start end))
       (- end start))
     void))
  (define remaining units)
  (define completed 0)
  (define-values (record-unit! inputs input-count) (make-input-history (reverse units)))
  (define clock (make-replaying-mdl-clock observations
                  #:turn (lambda () (if live? (input-count) completed))))
  (define current-origin #f)
  (define session #f)
  (define patched-save #f)
  (define patched-restore #f)

  (define (input-observer kind info)
    (when (eq? kind 'complete)
      (define unit (read-unit info))
      (cond [live? (record-unit! unit)]
            [else
             (unless (and (pair? remaining) (equal? (car remaining) unit))
               (refuse-image "replayed input differs at unit ~a" (add1 completed)))
             (set! remaining (cdr remaining))
             (set! completed (add1 completed))
             (when (and (pair? pending-joins) (> completed (game-join-turn (car pending-joins))))
               (refuse-image "missing earlier SAVE boundary"))])))

  (define (save-observer caller file-spec)
    (when (patched-call? session "DO-SAVE" patched-save caller file-spec)
      (cond
       [live?
        (persist (serialize-image session capture (inputs) (mdl-clock-observations clock)
                                  time-zone clock-provenance "unknown" joins))]
       [(and (pair? pending-joins) (= completed (game-join-turn (car pending-joins))))
        (define join (car pending-joins))
        (set! pending-joins (cdr pending-joins))
        (raise (continue-replay join))]
       [(null? remaining)
        (define served (mdl-clock-observations clock))
        (define-values (actual rng)
          (save-call-snapshot session capture completed served time-zone))
        (unless (and (null? pending-joins) (eof-object? (peek-byte replay-input))
                     (equal? served observations)
                     (equal? actual expected)
                     (equal? rng (hash-ref doc 'rng)))
          (refuse-image "SAVE-time verification differs from the image"))
        (raise (verified-save actual
                              (lambda (restoring-session seed wall zone)
                                (define actual-rng (mdl-session-random-snapshot restoring-session))
                                (define draws (random36-state-draws actual-rng))
                                (define derived (game-origin-state seed draws))
                                (unless (equal? (random36-state-words actual-rng)
                                                (random36-state-words derived))
                                  (error 'RESTORE "restoring RNG did not match its START origin"))
                                (set! joins (append joins (list (game-join completed seed draws zone))))
                                (set! current-origin seed)
                                (mdl-session-transfer-random! restoring-session session)
                                (mdl-clock-finish-replay! clock #:wall (bounded-clock wall (length served))
                                                          #:mode 'wall)
                                (mdl-session-set-time-zone! session zone)
                                (set! live? #t)
                                (parameterize ([current-security-guard
                                                (no-write-guard (current-security-guard))])
                                  (mdl-session-run-interactive session #f)))))])))

  (with-handlers ([verified-save? values]
                  [exn:fail:mdl-clock-replay? (lambda (e) (refuse-image "~a" (exn-message e)))]
                  [exn:fail:mdl-input-exhausted?
                   (lambda (_e)
                     (refuse-image "input ended before the verified SAVE call"))])
    (parameterize ([current-security-guard (no-write-guard (current-security-guard))])
      (set! session
            (make-mdl-session root #:input-port input
                              #:output-port output
                              #:clock clock #:time-zone time-zone
                              #:input-observer input-observer #:save-observer save-observer
                              #:restore-observer
                              (lambda (caller file-spec)
                                (unless (patched-call? session "DO-RESTORE" patched-restore caller file-spec)
                                  (error 'RESTORE "unexpected RESTORE caller in image reconstruction"))
                                ;; Prior RESTOREs recorded by this profile
                                ;; were failed lookups. No slot I/O in replay.
                                (if live? (restore session current-origin) #f))
                              #:source-verifier verify-game-source!
                              #:read-only-files zork-read-only-files))
      (set! patched-save (load-game! session))
      (set! patched-restore (mdl-session-global session "DO-RESTORE"))
      (let loop ([entry (replay-profile-entry-function game-image-profile)])
        (define result
          (with-handlers ([continue-replay? values])
            (mdl-session-run-interactive session entry)))
        (unless (continue-replay? result)
          (refuse-image "game ended before the verified SAVE call"))
        (define join (continue-replay-join result))
        (mdl-session-install-random-snapshot!
         session (game-origin-state (game-join-seed join) (game-join-draws join)))
        (mdl-session-set-time-zone! session (game-join-zone join))
        (loop #f)))))

(define (game-image-reconstruct image #:source-root [root zork-default-source-root])
  (verified-save-verification (reconstruct image root)))

(struct restore-transfer (source seed candidate))

(define (game-command-play #:source-root [root zork-default-source-root]
                          #:input [in (current-input-port)]
                          #:output [out (current-output-port)]
                          #:clock [wall real-mdl-clock]
                          #:time-zone [time-zone 'local]
                          #:save-dir dir
                          #:on-save-failure [on-save-failure void])
  (define physical (private-game-dir dir root))
  ;; Reconstruction starts with host parameters rather than inheriting the
  ;; suspended session's dynamic activations and host error handlers.
  (define host-parameters (current-parameterization))
  (define host-guard (current-security-guard))
  (define persist
    (make-reporting-persist root physical host-guard (current-error-port) on-save-failure))
  ;; A failed restore leaves the active session intact (maintainer decision
  ;; D2, 2026-11-29): an absent, unreadable, invalid or divergent image makes
  ;; RESTORE return FALSE and play goes on. An absent image is silent, as
  ;; natively. For an image that exists but is refused the launcher says why
  ;; on the host's error port: the game has already printed "Restored." and
  ;; would otherwise give the player no sign that nothing was restored. Any
  ;; other failure while the candidate is built is a host or runtime defect
  ;; and stays strict (tests/game_command_activation_test.rkt).
  (define host-error-port (current-error-port))
  (define (refused failure)
    (fprintf host-error-port "zork: the saved game was not restored: ~a\n" (exn-message failure))
    (flush-output host-error-port)
    #f)
  (define (restore source seed)
    (define candidate
      (call-with-parameterization
       host-parameters
       (lambda ()
         (define slot
           (with-handlers ([exn:fail? (lambda (_store-failure) #f)])
             (slot-path (private-game-dir physical root) game-image-slot)))
         (define image
           (and slot (or (file-exists? slot) (link-exists? slot))
                (with-handlers ([exn:fail? refused])
                  (load-slot (private-game-dir physical root) game-image-slot))))
         (and image
              (with-handlers ([exn:fail:game-image? refused]
                              [exn:fail:replay-restore? refused])
                (reconstruct image root #:live-input in #:live-output out #:restore restore
                             #:persist persist))))))
    (if candidate (raise (restore-transfer source seed candidate)) #f))
  (let loop ([run (lambda ()
                   (record-run #:source-root root #:input in #:output out #:clock wall
                               #:time-zone time-zone #:save-dir physical #:restore restore
                               #:persist persist))])
    (define result (with-handlers ([restore-transfer? values]) (run)))
    (if (restore-transfer? result)
        (loop (lambda ()
                ((verified-save-resume! (restore-transfer-candidate result))
                 (restore-transfer-source result) (restore-transfer-seed result) wall time-zone)))
        result)))
