#lang racket/base
;; C3 history regression. The player can make a new SAVE after a successful
;; restore. The next process must reconstruct both SAVE boundaries.
(require rackunit racket/file racket/string
         "../mdl/loader.rkt" "../mdl/replay.rkt"
         "../zork/game-command.rkt" "../zork/game-history.rkt" "../zork/save-store.rkt")

(define dir (make-temporary-file "c3-resave-history-~a" 'directory))
(file-or-directory-permissions dir #o700)
(define (play commands epoch)
  (define output (open-output-string))
  (define result
    (game-command-play
     #:input (open-input-string commands) #:output output
     #:time-zone 'utc #:clock (make-fixed-mdl-clock epoch) #:save-dir dir))
  (check-equal? (mdl-session-outcome-kind result) 'quit)
  (get-output-string output))

(dynamic-wind
 void
 (lambda ()
   (play "north\nsave\nquit\ny\n" 250776000)
   (define first (load-slot dir game-image-slot))
   (play "restore\neast\nopen window\nwest\nsave\nquit\ny\n" 250779725)
   (define second (load-slot dir game-image-slot))
   (check-not-equal? second first)
   (define history (canonical-json-parse second))
   (check-equal? (hash-ref history 'format) game-history-format)
   (define marker (car (hash-ref history 'joins)))
   (check-equal? (car marker) 2)
   (define moved (checkpoint-reseal (hash-set history 'joins (list (cons 3 (cdr marker))))))
   (check-exn #rx"missing earlier SAVE boundary" (lambda () (game-image-reconstruct moved)))
   (define output (play "restore\nscore\nquit\ny\n" 250783450))
   (check-regexp-match #rx">Restored\\.\r?\nYou are in the kitchen of the white house" output)
   (check-true (string-contains? output "Your score would be 10 [total of 500 points], in 7 moves."))
   (check-equal? (load-slot dir game-image-slot) second))
 (lambda () (delete-directory/files dir)))
