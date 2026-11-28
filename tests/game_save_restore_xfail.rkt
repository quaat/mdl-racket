#lang racket/base
;; Expected failure before #172 C3: the pinned game's own save/restore must
;; resume from the SAVE call, not merely return from RESTORE or use a later
;; RDCOM prompt checkpoint. Native oracle: C1 P7-rollback, fixed clock E.
;; This file is deliberately outside make test until the implementation
;; makes it pass; its failing exit is recorded in C3-FAIL-BEFORE.md.
(require rackunit racket/string "../zork/main.rkt" "../mdl/runtime/clock.rkt")

(define out (open-output-string))
(define result
  (run-zork #:input (open-input-string "save\nnorth\nrestore\nlook\nscore\ninventory\n")
            #:output out #:notice? #f
            #:clock (make-fixed-mdl-clock 250776000) #:time-zone 'utc))
(define transcript (get-output-string out))
(check-true (zork-result? result))
(check-true (regexp-match? #rx"Restored\\.\\r?\\nYou are in an open field west of a big white house"
                           transcript))
(check-true (string-contains? transcript "Your score would be 0 [total of 500 points], in 3 moves."))
