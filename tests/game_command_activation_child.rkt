#lang racket/base
;; Process boundary for the C3 activation probe. The public launcher will
;; use this adapter when repeated SAVE after RESTORE is supported.
(require "../mdl/loader.rkt" "../zork/game-command.rkt")

(module+ main
  (define args (current-command-line-arguments))
  (unless (= (vector-length args) 3) (error 'activation-child "expected directory, epoch and zone"))
  (with-handlers ([exn:fail:mdl-input-exhausted? (lambda (_e) (exit 4))])
    (define outcome
      (game-command-play
       #:clock (make-fixed-mdl-clock (string->number (vector-ref args 1)))
       #:time-zone (string->symbol (vector-ref args 2)) #:save-dir (vector-ref args 0)))
    (exit (if (eq? (mdl-session-outcome-kind outcome) 'quit) 0 1))))
