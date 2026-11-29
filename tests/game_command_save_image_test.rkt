#lang racket/base
;; C3 option A: the game-command image is captured at the patched DO-SAVE
;; call, before the lamp demon runs. This is not the C2 prompt checkpoint.
(require rackunit racket/runtime-path racket/file racket/string racket/list file/sha1
         "../mdl/loader.rkt" "../mdl/replay.rkt"
         "../mdl/runtime/clock.rkt"
         "../zork/persistence.rkt" "../zork/save-store.rkt"
         "../zork/game-command.rkt")

(define-runtime-path game-root "../.cache/upstream/mdlzork/mdlzork_771212/patched_confusion")
(define epoch 250776000)
(define commands
  (string-append "north\neast\nopen window\nwest\nwest\n"
                 "take lamp\nturn on lamp\nsave\n"))
(define dir (make-temporary-file "c3-game-save-~a" 'directory))
(file-or-directory-permissions dir #o700)
(define no-save-dir (make-temporary-file "c3-game-no-save-~a" 'directory))
(file-or-directory-permissions no-save-dir #o700)
(define copy-base (make-temporary-file "c3-game-copy-~a" 'directory))
(file-or-directory-permissions copy-base #o700)
(define copy-root (build-path copy-base "game"))
(copy-directory/files game-root copy-root)
(define upstream-alias (build-path copy-base "upstream-alias"))
(make-file-or-directory-link (simplify-path game-root) upstream-alias)
(call-with-output-file (build-path copy-root "77patch.mud")
  (lambda (out) (display "\n; deliberately modified source for rejection test\n" out))
  #:exists 'append)
(define (hex bs) (bytes->hex-string (sha256-bytes (open-input-bytes bs))))
(dynamic-wind
 void
 (lambda ()
   (define output (open-output-string))
   ;; A custom source root must not weaken the repository-owned upstream
   ;; exclusion, and modified content must not be labeled as the pin.
   (check-exn #rx"save directory must be outside .cache/upstream"
              (lambda ()
                (game-command-record-run #:source-root copy-root
                                         #:input (open-input-string "save\n")
                                         #:output (open-output-string)
                                         #:clock (make-fixed-mdl-clock epoch)
                                         #:time-zone 'utc
                                         #:save-dir (simplify-path game-root))))
   (check-exn #rx"save directory must be outside .cache/upstream"
              (lambda ()
                (game-command-record-run #:source-root copy-root
                                         #:input (open-input-string "save\n")
                                         #:output (open-output-string)
                                         #:clock (make-fixed-mdl-clock epoch)
                                         #:time-zone 'utc
                                         #:save-dir upstream-alias)))
   (check-exn #rx"pinned game file hash mismatch"
              (lambda ()
                (game-command-record-run #:source-root copy-root
                                         #:input (open-input-string "save\n")
                                         #:output (open-output-string)
                                         #:clock (make-fixed-mdl-clock epoch)
                                         #:time-zone 'utc
                                         #:save-dir dir)))
   ;; SAVE-IT's startup SAVE record must not create a game-command image.
   (with-handlers ([exn:fail:mdl-input-exhausted? void])
     (game-command-record-run #:source-root game-root
                              #:input (open-input-string "look\n")
                              #:output (open-output-string)
                              #:clock (make-fixed-mdl-clock epoch)
                              #:time-zone 'utc
                              #:save-dir no-save-dir))
   (check-false (file-exists? (slot-path no-save-dir "zork-game")))
   (with-handlers ([exn:fail:mdl-input-exhausted? void])
     (game-command-record-run #:source-root game-root
                              #:input (open-input-string commands)
                              #:output output
                              #:clock (make-fixed-mdl-clock epoch)
                              #:time-zone 'utc
                              #:save-dir dir))
   (define text (get-output-string output))
   (check-true (string-contains? text "Saving."))
   (define image (load-slot dir "zork-game"))
   (define doc (game-image-validate image #:source-root game-root))
   (check-equal? (hash-ref doc 'format) replay-checkpoint-format)
   (check-equal? (hash-ref doc 'profile) "zork-1977-game-save-call/v1")
   (check-equal? (last (hash-ref doc 'input)) '("save\n" "stop"))
   (define ver (hash-ref doc 'verification))
   (check-equal? (hash-ref ver 'moves) 8)
   (check-equal? (hash-ref (hash-ref ver 'state) 'moves) "8")
   (check-true (string-contains? (hash-ref (hash-ref ver 'state) 'clock_events)
                                 "LNTIN 349 T"))
   ;; The image ends before DO-SAVE prints Saving.; the live turn's demon
   ;; reduces the lamp to 348, which must not appear as the image state.
   (define prefix (substring text 0 (caar (regexp-match-positions #rx"Saving\\." text))))
   (check-equal? (hash-ref ver 'transcript_sha256) (hex (string->bytes/utf-8 prefix)))
   (check-equal? (hash-ref ver 'transcript_bytes) (bytes-length (string->bytes/utf-8 prefix)))
   (check-exn #rx"checkpoint profile"
              (lambda () (replay-validate-checkpoint zork-replay-profile image
                                                     #:source-root game-root))))
 (lambda ()
   (delete-directory/files dir)
   (delete-directory/files no-save-dir)
   (delete-file upstream-alias)
   (delete-directory/files copy-base)))
