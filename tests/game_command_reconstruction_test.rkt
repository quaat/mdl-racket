#lang racket/base
;; Option A reconstructs the state inside SAVE before transitioning to RDCOM.
(require rackunit racket/file racket/list racket/string
         "../mdl/loader.rkt" "../mdl/replay.rkt"
         "../zork/game-command.rkt" "../zork/save-store.rkt")

(define dir (make-temporary-file "c3-reconstruction-~a" 'directory))
(file-or-directory-permissions dir #o700)
(dynamic-wind
 void
 (lambda ()
   (with-handlers ([exn:fail:mdl-input-exhausted? void])
     (game-command-record-run
      #:input (open-input-string
               "north\neast\nopen window\nwest\nwest\ntake lamp\nturn on lamp\nsave\n")
      #:output (open-output-string)
      #:clock (make-fixed-mdl-clock 250776000) #:time-zone 'utc #:save-dir dir))
   (define image (load-slot dir game-image-slot))
   (define doc (game-image-validate image))
   (define reconstructed (game-image-reconstruct image))
   (check-equal? reconstructed (hash-ref doc 'verification))
   (check-equal? (hash-ref reconstructed 'moves) 8)
   (check-true (string-contains? (hash-ref (hash-ref reconstructed 'state) 'clock_events)
                                 "LNTIN 349 T"))
   ;; Recompute the outer checksum to exercise reconstruction, rather
   ;; than get an earlier integrity rejection.
   (define altered
     (checkpoint-reseal
      (hash-update doc 'verification (lambda (v) (hash-set v 'moves 9)))))
   (check-exn #rx"SAVE-time verification differs" (lambda () (game-image-reconstruct altered)))
   (define bad-input
     (checkpoint-reseal
      (hash-update doc 'input (lambda (units) (append (drop-right units 1) '(("look\n" "stop")))))))
   (check-exn #rx"before the verified SAVE call|replayed input differs"
              (lambda () (game-image-reconstruct bad-input)))
   (define original-clock (hash-ref doc 'observations))
   (define bad-clock
     (checkpoint-reseal
      (hash-set (hash-update doc 'verification
                             (lambda (v) (hash-set v 'observations (add1 (length original-clock)))))
                'observations (append original-clock '((250776000 0 8))))))
   (check-exn #rx"SAVE-time verification differs" (lambda () (game-image-reconstruct bad-clock)))
   (check-equal? (load-slot dir game-image-slot) image))
 (lambda () (delete-directory/files dir)))
