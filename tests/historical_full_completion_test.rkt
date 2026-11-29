#lang racket/base
(require rackunit racket/list racket/runtime-path racket/string json
         "m4_completion_support.rkt" "m4_scenario_runner.rkt" "m4_thief_checkpoint.rkt"
         "../mdl/loader.rkt" "../zork/persistence.rkt")

(define-runtime-path inventory-path "../docs/evidence/M4/completion-source-inventory.json")
(define inventory (call-with-input-file inventory-path read-json))
(define native (hash-ref completion-reference 'fresh))
(define commands (hash-ref route 'commands))
(define turn 0)
(define seen (make-hasheqv))
(define checks
  (for/hasheqv ([row (in-list (hash-ref native 'checkpoints))])
    (values (hash-ref row 'turn) row)))
(define keys (sort (hash-keys checks) <))
(check-equal? keys (hash-ref route 'observe_after))
(check-equal? (hash-ref native 'exit_statuses) '(0 0 0))
(check-equal? (hash-ref native 'seed_arguments) "(10438660480)")

(define output (open-output-string))
(define session #f)
(define (snapshot!)
  (when (hash-has-key? checks turn)
    (define expected (hash-ref checks turn))
    (define (global name) (mdl-session-global session name))
    (define (state-mark)
      (define rng (mdl-session-random-snapshot session))
      (list (random36-state-words rng) (random36-state-draws rng)
            (mdl-session-storage-stats session)
            (length (mdl-session-mdl-errors session)) (file-position output)))
    (define before (state-mark))
    (define vehicle (field session (global "WINNER") "AVEHICLE"))
    (define actual
      (for/fold ([cp (hash-set (thief-checkpoint session) 'vehicle
                               (or-false vehicle (lambda (v) (render session (field session v "OID")))))])
                ([p (in-list '((light_shaft . "LIGHT-SHAFT") (score_max . "SCORE-MAX")
                               (glacier . "GLACIER-FLAG!-FLAG") (rainbow . "RAINBOW!-FLAG")
                               (gate . "LLD-FLAG!-FLAG") (cage . "CAGE-SOLVE!-FLAG")
                               (bucket_top . "BUCKET-TOP!-FLAG") (carousel_flip . "CAROUSEL-FLIP!-FLAG")
                               (safe . "SAFE-FLAG!-FLAG")))])
        (hash-set cp (car p) (render session (global (cdr p))))))
    (check-equal? (state-mark) before (format "read-only observation after command ~a" turn))
    (for ([(key value) (in-hash expected)] #:unless (eq? key 'turn))
      (check-equal? (hash-ref actual key) (strip-trailers value) (format "turn ~a ~a" turn key)))
    (hash-set! seen turn actual)))

(define (read-command kind _)
  (case kind
    [(enter) (snapshot!)]
    [(complete) (set! turn (add1 turn))]))

(define guard
  (make-security-guard
   (current-security-guard)
   (lambda (_who path modes)
     (when (and path (or (memq 'write modes) (memq 'delete modes)))
       (error 'm4-completion "write during game evaluation: ~a" path)))
   (lambda _ (error 'm4-completion "network access during game evaluation"))))
(define clock (hash-ref route 'clock))
(check-equal? clock (hasheq 'epoch 250776000 'tz "UTC"))
(parameterize ([current-security-guard guard])
  (set! session
        (make-mdl-session zork-default-source-root
                          #:input-port (open-input-string (string-append (string-join commands "\n") "\n"))
                          #:output-port output #:source-verifier verify-completion-source
                          #:input-observer read-command
                          #:clock (make-fixed-mdl-clock (hash-ref clock 'epoch)) #:time-zone 'utc))
  (check-equal? (hash-ref (mdl-session-load! session "77loadall.mud") 'status) "PASS")
  (check-equal? (mdl-session-outcome-kind (mdl-session-run-interactive session "SAVE-IT")) 'quit)
  (snapshot!))

(check-equal? turn (length commands))
(check-equal? (sort (hash-keys seen) <) keys)
(define final (hash-ref seen turn))
(check-equal? (hash-ref final 'here) "LROOM")
(check-equal? (hash-ref final 'raw_score) "318")
(check-equal? (hash-ref final 'ascore) "500")
(check-equal? (hash-ref final 'score_max) "500")
(check-equal? (hash-ref final 'light_shaft) "0")
(check-equal? (hash-ref final 'deaths) "0")
(define treasures
  (for/list ([o (in-list (hash-ref inventory 'objects))]
             #:when (positive? (hash-ref o 'deposit_points)))
    (hash-ref o 'id)))
(check-equal? (length treasures) 23)
(check-equal? (sort (regexp-match* #rx"[A-Z0-9]+" (hash-ref final 'tcase_contents)) string<?)
              (sort treasures string<?))
(define text (get-output-string output))
(assert-game-output text native)
(assert-completion-result text)
