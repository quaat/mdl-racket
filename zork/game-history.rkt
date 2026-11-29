#lang racket/base
;; The outer envelope for a game-command image recorded after activation.
;; The enclosed image retains the base SAVE-call replay schema.
(require racket/list "../mdl/replay.rkt" "../mdl/runtime/clock.rkt"
         "../mdl/runtime/random36.rkt")

(provide game-history-format
         (struct-out game-join)
         game-history-unpack game-history-pack game-origin-state)

(define game-history-format "mdl-zork-game-history/v1")
(define max-joins 256)
(define max-draws 1000000)
(struct game-join (turn seed draws zone) #:transparent)

(define (game-origin-state seed draws)
  ;; Pinned START (77rooms.mud:291) is the only seeded RANDOM call.
  ;; All earlier game replay and subsequent draws use the same transition.
  (unless (and (exact-integer? seed) (<= 0 seed (sub1 (expt 2 35)))
               (exact-integer? draws) (<= 1 draws max-draws))
    (error 'game-history "invalid RANDOM origin"))
  (define rng (make-random36-state))
  (random36-next! rng seed)
  (for ([_ (in-range 1 draws)]) (random36-next! rng))
  rng)

(define (game-history-unpack bs)
  (unless (and (bytes? bs) (<= 1 (bytes-length bs) (hash-ref replay-limits 'bytes)))
    (error 'game-history "invalid or oversized history"))
  (define envelope (canonical-json-parse bs))
  (cond
    [(and (hash? envelope) (equal? (hash-ref envelope 'format #f) game-history-format))
     (unless (and (equal? '(checksum format image joins) (sort (hash-keys envelope) symbol<?))
                  (bytes=? (checkpoint-reseal envelope) bs)
                  (hash? (hash-ref envelope 'image))
                  (list? (hash-ref envelope 'joins))
                  (<= 1 (length (hash-ref envelope 'joins)) max-joins))
       (error 'game-history "invalid history envelope"))
     (define doc (hash-ref envelope 'image))
     (define units (hash-ref doc 'input #f))
     (unless (list? units) (error 'game-history "missing input history"))
     (define final-turn (length units))
     (define-values (seen _turn _draws)
       (for/fold ([seen '()] [previous 0] [total-draws 0])
                 ([join (in-list (hash-ref envelope 'joins))])
         (unless (and (list? join) (= 4 (length join)))
           (error 'game-history "invalid continuation marker"))
         (define turn (first join))
         (define seed (second join))
         (define draws (third join))
         (define zone (fourth join))
         (unless (and (exact-integer? turn) (< previous turn final-turn)
                      (exact-integer? seed) (<= 0 seed (sub1 (expt 2 35)))
                      (exact-positive-integer? draws) (<= (+ total-draws draws) max-draws)
                      (member zone '("utc" "local")))
           (error 'game-history "invalid or out-of-order continuation marker"))
         (values (cons (game-join turn seed draws (string->symbol zone)) seen)
                 turn (+ total-draws draws))))
     (values (canonical-json-bytes doc) (reverse seen))]
    [else (values bs '())]))

(define (game-history-pack doc joins)
  (if (null? joins)
      (checkpoint-reseal doc)
      (checkpoint-reseal
       (hasheq 'format game-history-format
               'image (hash-set doc 'checksum
                                (hash-ref (canonical-json-parse (checkpoint-reseal doc)) 'checksum))
               'joins (for/list ([join (in-list joins)])
                        (list (game-join-turn join) (game-join-seed join) (game-join-draws join)
                              (symbol->string (game-join-zone join))))))))
