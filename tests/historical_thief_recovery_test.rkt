#lang racket/base
;; The long route compares one continuous transcript and the checkpoints
;; at theft, combat, recovery, deposit, removal, redeposit, and quit.
(require rackunit racket/file racket/runtime-path racket/string json file/sha1
         "m4_scenario_runner.rkt" "m4_thief_checkpoint.rkt"
         "../mdl/loader.rkt" "../zork/persistence.rkt"
         "../zork/pinned-game-manifest.rkt")

(define-runtime-path route-path "../docs/evidence/M4/thief-recovery-route.json")
(define-runtime-path reference-path "../docs/evidence/M4/thief-recovery-reference.json")
(define route (call-with-input-file route-path read-json))
(define ref (call-with-input-file reference-path read-json))
(define (digest content) (bytes->hex-string (sha256-bytes (open-input-bytes content))))
(check-equal? (hash-ref ref 'route_sha256) (digest (file->bytes route-path)))
(check-equal? (hash-ref ref 'source_commit) pinned-game-commit)
(for ([pin (in-list pinned-game-files)])
  (check-equal? (hash-ref (hash-ref ref 'source_sha256) (string->symbol (car pin))) (cadr pin)))
(check-equal? (hash-ref ref 'confusion_sha256)
              "6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789")
(check-equal? (hash-ref ref 'exit_statuses) '(0 0 0))
(check-equal? (hash-ref ref 'natural_seed_arguments) "(10438660480)")
(check-equal? (hash-ref ref 'clock) (hasheq 'epoch 250776000 'tz "UTC"))

(define commands (hash-ref route 'commands))
(define checkpoints (hash-ref ref 'checkpoints))
(check-equal? (map (lambda (row) (hash-ref row 'turn)) checkpoints)
              (hash-ref route 'observe_after))
(define seen (make-hasheqv))
(define checks
  (for/hasheqv ([row (in-list checkpoints)]) (values (hash-ref row 'turn) row)))
(define (source-verifier name content)
  (define expected (assoc name pinned-game-files))
  (unless (and expected (equal? (cadr expected) (digest content)))
    (error 'thief-recovery "pinned game source changed: ~a" name)))
(define output (open-output-string))
(define turn 0)
(define session #f)
(define (snapshot!)
  (when (hash-has-key? checks turn)
    (define expected (hash-ref checks turn))
    (define rng (mdl-session-random-snapshot session))
    (define storage (mdl-session-storage-stats session))
    (define output-before (file-position output))
    (define errors-before (length (mdl-session-mdl-errors session)))
    (define actual (thief-checkpoint session))
    (define after-rng (mdl-session-random-snapshot session))
    (check-equal? (random36-state-words after-rng) (random36-state-words rng))
    (check-equal? (random36-state-draws after-rng) (random36-state-draws rng))
    (check-equal? (mdl-session-storage-stats session) storage)
    (check-equal? (file-position output) output-before)
    (check-equal? (length (mdl-session-mdl-errors session)) errors-before)
    (for ([(key value) (in-hash expected)] #:unless (eq? key 'turn))
      (check-equal? (hash-ref actual key) (strip-trailers value)
                    (format "turn ~a field ~a" turn key)))
    (hash-set! seen turn actual)))
(define (observe kind _)
  (case kind
    [(enter) (snapshot!)]
    [(complete) (set! turn (add1 turn))]))

(define guard
  (make-security-guard (current-security-guard)
                       (lambda (_who path modes)
                         (when (and path (or (memq 'write modes) (memq 'delete modes)))
                           (error 'thief-recovery "write during evaluation: ~a" path)))
                       (lambda _ (error 'thief-recovery "network access during evaluation"))))
(parameterize ([current-security-guard guard])
  (set! session
        (make-mdl-session zork-default-source-root
                          #:input-port (open-input-string (string-append (string-join commands "\n") "\n"))
                          #:output-port output #:source-verifier source-verifier
                          #:input-observer observe
                          #:clock (make-fixed-mdl-clock 250776000) #:time-zone 'utc))
  (check-equal? (hash-ref (mdl-session-load! session "77loadall.mud") 'status) "PASS")
  (check-equal? (mdl-session-outcome-kind (mdl-session-run-interactive session "SAVE-IT")) 'quit)
  (snapshot!))
(check-equal? turn (length commands))
(check-equal? (sort (hash-keys seen) <) (hash-ref route 'observe_after))
(define (at k key) (hash-ref (hash-ref seen k) key))
(check-equal? (at 13 'robber_hobjs) "(PAINT)")
(check-equal? (at 214 'thief_ocapac) "0")
(check-equal? (at 214 'robber_haction) "#FALSE ()")
(check-equal? (at 214 'paint_oroom) "TREAS")
(check-equal? (at 223 'paint_ocan) "TCASE")
(check-equal? (map (lambda (k) (at k 'ascore)) '(223 225 227 229)) '("116" "109" "116" "116"))
(check-equal? (at turn 'deaths) "0")

(define stdout (hash-ref ref 'stdout))
(check-equal? (digest (string->bytes/latin-1 stdout)) (hash-ref ref 'stdout_sha256))
(define text (get-output-string output))
(define start (regexp-match-positions #rx"Welcome to Dungeon\\." text))
(check-not-false start "expected the original game banner")
(check-equal? (substring text (caar start)) stdout)
