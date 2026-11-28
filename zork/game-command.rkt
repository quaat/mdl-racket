#lang racket/base
;; Pinned December 1977 game's SAVE-call image, owned by the host. This
;; module records and verifies images at the SAVE call. A separate
;; continuation boundary will activate the verified game on RESTORE.
;; MDL never receives a host path or write capability.
(require racket/list racket/path racket/port racket/string racket/runtime-path file/sha1
         "../mdl/loader.rkt" "../mdl/replay.rkt"
         "../mdl/runtime/clock.rkt" "../mdl/runtime/random36.rkt"
         "persistence.rkt" "game-files.rkt" "save-store.rkt"
         "pinned-game-manifest.rkt")

(provide game-command-record-run game-image-validate game-image-profile
         game-image-reconstruct game-command-play
         game-image-slot)

(define game-image-slot "zork-game")
(define game-file-spec "<SAVEFILE>ZORK.SAVE")
(define-runtime-path repository-upstream "../.cache/upstream")
(define game-image-profile
  (struct-copy replay-profile zork-replay-profile
               [name "zork-1977-game-save-call/v1"]))

(define (game-image-validate bs #:source-root [root zork-default-source-root])
  (check-pinned-game-files! root)
  (replay-validate-checkpoint game-image-profile bs #:source-root root))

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

(define (private-game-dir dir root)
  (unless (path-string? dir)
    (raise-argument-error 'game-command-record-run "path-string?" dir))
  (when (memq 'up (explode-path dir))
    (error 'game-command-record-run "save directory may not contain .."))
  (unless (directory-exists? dir)
    (error 'game-command-record-run "save directory does not exist: ~a" dir))
  (define physical (normalize-path dir))
  (define (within? path parent)
    (define relative (find-relative-path (normalize-path parent) path #:more-than-root? #f))
    (or (equal? (explode-path path) (explode-path (normalize-path parent)))
        (and (relative-path? relative) (not (memq 'up (explode-path relative))))))
  (when (or (and (directory-exists? repository-upstream)
                 (within? physical repository-upstream))
            (within? physical root))
    (error 'game-command-record-run "save directory must be outside .cache/upstream"))
  (unless (= (bitwise-and (file-or-directory-permissions physical 'bits) #o777) #o700)
    (error 'game-command-record-run "save directory must be private (mode 0700)"))
  physical)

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

(define (record-run #:source-root [root zork-default-source-root]
                                 #:input [in (current-input-port)]
                                 #:output [out (current-output-port)]
                                 #:clock [source real-mdl-clock]
                                 #:time-zone [time-zone 'local]
                                 #:save-dir dir
                                 #:runtime-commit [runtime-commit "unknown"]
                                 #:restore [restore #f])
  (unless (input-port? in) (raise-argument-error 'game-command-record-run "input-port?" in))
  (unless (output-port? out) (raise-argument-error 'game-command-record-run "output-port?" out))
  (unless (mdl-clock? source) (raise-argument-error 'game-command-record-run "mdl-clock?" source))
  (unless (mdl-time-zone? time-zone)
    (raise-argument-error 'game-command-record-run "(or/c 'local 'utc)" time-zone))
  (define physical-dir (private-game-dir dir root))
  (check-pinned-game-files! root)
  (define host-guard (current-security-guard))
  (define capture (open-output-bytes))
  (define input-log '())                    ; newest first
  (define completed 0)
  (define input-bytes 0)
  (define clock-reads 0)
  (define bounded-source
    (make-mdl-clock
     (lambda ()
       (set! clock-reads (add1 clock-reads))
       (when (> clock-reads (limit 'observations))
         (error 'game-command-record-run "clock history exceeds the replay limit"))
       (mdl-clock-now source))
     #:live? (mdl-clock-live? source)))
  (define clock (make-recording-mdl-clock bounded-source #:turn (lambda () completed)))
  (define session #f)
  (define patched-save #f)
  (define patched-restore #f)
  (define files #f)

  (define (input-observer kind info)
    (when (eq? kind 'complete)
      (define raw (hash-ref info 'raw))
      (define reason (hash-ref info 'reason))
      (set! input-bytes (+ input-bytes (bytes-length (string->bytes/utf-8 raw))))
      (when (or (>= completed (limit 'input-units))
                (> (string-length raw) (limit 'string-chars))
                (> input-bytes (limit 'bytes)))
        (error 'game-command-record-run "input history exceeds the replay limit"))
      (set! input-log (cons (cons raw reason) input-log))
      (set! completed (add1 completed))))

  (define (save-observer caller file-spec)
    (when (patched-call? session "DO-SAVE" patched-save caller file-spec)
      (define observations (mdl-clock-observations clock))
      (when (> (length observations) (limit 'observations))
        (error 'game-command-record-run "clock history exceeds the replay limit"))
      (check-pinned-game-files! root)
      (define-values (verification rng)
        (save-call-snapshot session capture completed observations time-zone))
      (define input
        (for/list ([u (in-list (reverse input-log))])
          (list (car u) (symbol->string (cdr u)))))
      (define doc
        (hasheq
         'format replay-checkpoint-format
         'profile (replay-profile-name game-image-profile)
         'rng rng
         'source (hasheq 'upstream ((replay-profile-upstream game-image-profile))
                         'entry_file (replay-profile-entry-file game-image-profile)
                         'entry_function (replay-profile-entry-function game-image-profile)
                         'files files 'manifest_sha256 (manifest-hash files))
         'runtime (hasheq 'commit runtime-commit
                          'racket (format "Racket ~a (~a)" (version) (system-type 'vm)))
         'clock (hasheq 'time_zone (symbol->string time-zone)
                        'boot_clock (if (eq? source real-mdl-clock) "real" "host"))
         'observations (for/list ([o (in-list observations)])
                         (list (clock-observation-seconds o)
                               (clock-observation-micros o)
                               (clock-observation-turn o)))
         'input input
         'verification verification))
      (define image (checkpoint-reseal doc))
      (when (> (bytes-length image) (limit 'bytes))
        (error 'game-command-record-run "game image exceeds ~a bytes" (limit 'bytes)))
      ;; Validate the exact bytes before exposing them to the host store.
      (game-image-validate image #:source-root root)
      (save-slot! (private-game-dir physical-dir root) game-image-slot image
                  #:host-guard host-guard)))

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
                                   (restore session)))
                            #:source-verifier verify-game-source!
                            #:read-only-files zork-read-only-files))
    (set! patched-save (load-game! session))
    (set! patched-restore (mdl-session-global session "DO-RESTORE"))
    (set! files (check-pinned-game-files! root))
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
(struct exn:fail:game-image exn:fail ())

(define (refuse-image format-string . args)
  (raise (exn:fail:game-image
          (apply format (string-append "game-image-reconstruct: " format-string) args)
          (current-continuation-marks))))

(define (reconstruct image root #:live-input [live-in #f]
                     #:live-output [live-out #f] #:restore [restore #f])
  (define doc (game-image-validate image #:source-root root))
  (define expected (hash-ref doc 'verification))
  (define units (hash-ref doc 'input))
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
  (define time-zone (string->symbol (hash-ref (hash-ref doc 'clock) 'time_zone)))
  (define capture (open-output-bytes))
  (define replay-output (capture-output (open-output-nowhere) capture))
  (define output
    (make-output-port
     'game-image-output always-evt
     (lambda (bs start end _non-block? _breakable?)
       (define out (if live? live-out replay-output))
       (if (= start end) (flush-output out) (write-bytes bs out start end))
       (- end start))
     void))
  (define remaining units)
  (define completed 0)
  (define clock (make-replaying-mdl-clock observations #:turn (lambda () completed)))
  (define session #f)
  (define patched-save #f)
  (define patched-restore #f)

  (define (input-observer kind info)
    (when (and (not live?) (eq? kind 'complete))
      (define unit (list (hash-ref info 'raw) (symbol->string (hash-ref info 'reason))))
      (unless (and (pair? remaining) (equal? (car remaining) unit))
        (refuse-image "replayed input differs at unit ~a" (add1 completed)))
      (set! remaining (cdr remaining))
      (set! completed (add1 completed))))

  (define (save-observer caller file-spec)
    (when (patched-call? session "DO-SAVE" patched-save caller file-spec)
      (when live?
        (error 'SAVE "writing a new image after RESTORE is not supported by this profile yet"))
      (when (null? remaining)
        (define served (mdl-clock-observations clock))
        (define-values (actual rng)
          (save-call-snapshot session capture completed served time-zone))
        (unless (and (eof-object? (peek-byte replay-input))
                     (equal? served observations)
                     (equal? actual expected)
                     (equal? rng (hash-ref doc 'rng)))
          (refuse-image "SAVE-time verification differs from the image"))
        (raise (verified-save actual
                              (lambda (restoring-session wall zone)
                                (mdl-session-transfer-random! restoring-session session)
                                (mdl-clock-finish-replay! clock #:wall wall #:mode 'wall)
                                (mdl-session-set-time-zone! session zone)
                                (set! live? #t)
                                (parameterize ([current-security-guard
                                                (no-write-guard (current-security-guard))])
                                  (mdl-session-run-interactive session #f))))))))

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
                                (if live? (restore session) #f))
                              #:source-verifier verify-game-source!
                              #:read-only-files zork-read-only-files))
      (set! patched-save (load-game! session))
      (set! patched-restore (mdl-session-global session "DO-RESTORE"))
      (mdl-session-run-interactive session (replay-profile-entry-function game-image-profile))
      (refuse-image "game ended before the verified SAVE call"))))

(define (game-image-reconstruct image #:source-root [root zork-default-source-root])
  (verified-save-verification (reconstruct image root)))

(struct restore-transfer (source candidate))

;; An activation probe for the game-command adapter. The CLI will select
;; this path once save after restore can be recorded in the image history.
(define (game-command-play #:source-root [root zork-default-source-root]
                          #:input [in (current-input-port)]
                          #:output [out (current-output-port)]
                          #:clock [wall real-mdl-clock]
                          #:time-zone [time-zone 'local]
                          #:save-dir dir)
  (define physical (private-game-dir dir root))
  ;; Reconstruction starts with host parameters rather than inheriting the
  ;; suspended session's dynamic activations and host error handlers.
  (define host-parameters (current-parameterization))
  (define (restore source)
    (define candidate
      (call-with-parameterization
       host-parameters
       (lambda ()
         (define image
           (with-handlers ([exn:fail? (lambda (_store-failure) #f)])
             (load-slot (private-game-dir physical root) game-image-slot)))
         (and image
              (with-handlers ([exn:fail:game-image? (lambda (_failure) #f)]
                              [exn:fail:replay-restore? (lambda (_failure) #f)])
                (reconstruct image root #:live-input in #:live-output out #:restore restore))))))
    (if candidate (raise (restore-transfer source candidate)) #f))
  (let loop ([run (lambda ()
                   (record-run #:source-root root #:input in #:output out #:clock wall
                               #:time-zone time-zone #:save-dir physical #:restore restore))])
    (define result (with-handlers ([restore-transfer? values]) (run)))
    (if (restore-transfer? result)
        (loop (lambda ()
                ((verified-save-resume! (restore-transfer-candidate result))
                 (restore-transfer-source result) wall time-zone)))
        result)))
