#lang racket/base
(require rackunit racket/file racket/path racket/string
         "../mdl/loader.rkt" "../zork/game-command.rkt" "../zork/save-store.rkt")

(define epoch 250776000)
(define dir (make-temporary-file "c3-activation-~a" 'directory))
(file-or-directory-permissions dir #o700)
(dynamic-wind
 void
 (lambda ()
   (define first-out (open-output-string))
   (define second-out (open-output-string))
   (define (play commands output seconds)
     (with-handlers ([exn:fail? (lambda (e)
                                 (eprintf "~a\n" (get-output-string output))
                                 (raise e))])
       (game-command-play
        #:input (open-input-string commands) #:output output
        #:clock (make-fixed-mdl-clock seconds) #:time-zone 'utc #:save-dir dir)))
   (check-equal? (mdl-session-outcome-kind (play "north\nsave\nquit\ny\n" first-out epoch))
                 'quit)
   (define image (load-slot dir game-image-slot))
   (check-equal? (mdl-session-outcome-kind
                  (play "restore\ntime\nscore\nquit\ny\n" second-out (+ epoch 3725)))
                 'quit)
   (define text (get-output-string second-out))
   (check-regexp-match #rx">Restored\\.\r?\nYou are facing the north side of a white house" text)
   (check-true (string-contains? text "1 hour, 2 minutes, and 5 seconds."))
   (check-true (string-contains? text "Your score would be 0 [total of 500 points], in 4 moves."))
   (check-false (string-contains? text "Saving."))
   (check-equal? (load-slot dir game-image-slot) image)

   ;; Fail an actual pinned-source read after the restoring game boots.
   ;; Internal failures must remain strict instead of becoming a missing
   ;; image result. The historical tree is only accessed through reads.
   (define restoring? #f)
   (define scripted (open-input-string "restore\nscore\n"))
   (define probe-input
     (make-input-port
      'activation-probe
      (lambda (buf)
        (set! restoring? #t)
        (read-bytes-avail!* buf scripted 0 1))
      #f void))
   (define guard
     (make-security-guard
      (current-security-guard)
      (lambda (_who path modes)
        (when (and restoring? path (memq 'read modes)
                   (equal? (file-name-from-path path) (string->path "77patch.mud")))
          (error 'activation-test "injected source read failure")))
      void))
   (check-exn #rx"injected source read failure"
              (lambda ()
                (parameterize ([current-security-guard guard])
                  (game-command-play
                   #:input probe-input #:output (open-output-string)
                   #:clock (make-fixed-mdl-clock epoch) #:time-zone 'utc #:save-dir dir))))

   (save-slot! dir game-image-slot #"damaged image")
   (define refused (open-output-string))
   (define refusal-note (open-output-string))
   (check-equal? (mdl-session-outcome-kind
                  (parameterize ([current-error-port refusal-note])
                    (play "restore\nscore\nquit\ny\n" refused epoch))) 'quit)
   ;; The game prints "Restored." for every refused image, so the launcher
   ;; says on the host's error port that nothing was restored (review M7).
   (check-regexp-match #rx"^zork: the saved game was not restored: [^\n]+\n$"
                       (get-output-string refusal-note))
   (check-regexp-match #rx">Restored\\.\r?\n>\r?\nYour score would be 0 \\[total of 500 points\\], in 2 moves\\."
                       (get-output-string refused))
   (check-equal? (load-slot dir game-image-slot) #"damaged image")
   ;; An absent image is the game's ordinary case and stays silent.
   (delete-file (build-path dir (string-append game-image-slot ".save")))
   (define absent-note (open-output-string))
   (define absent-out (open-output-string))
   (check-equal? (mdl-session-outcome-kind
                  (parameterize ([current-error-port absent-note])
                    (play "restore\nscore\nquit\ny\n" absent-out epoch))) 'quit)
   (check-equal? (get-output-string absent-note) "")
   (check-regexp-match #rx">Restored\\.\r?\n>" (get-output-string absent-out)))
 (lambda () (delete-directory/files dir)))
