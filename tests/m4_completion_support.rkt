#lang racket/base
(require rackunit racket/file racket/runtime-path racket/string json file/sha1
         "../zork/pinned-game-manifest.rkt")

(provide route completion-reference assert-game-output assert-completion-result
         verify-completion-source)

(define-runtime-path route-path "../docs/evidence/M4/full-completion-route.json")
(define-runtime-path reference-path "../docs/evidence/M4/full-completion-reference.json")
(define route (call-with-input-file route-path read-json))
(define completion-reference (call-with-input-file reference-path read-json))

(define (digest bs) (bytes->hex-string (sha256-bytes (open-input-bytes bs))))

(check-equal? (hash-ref completion-reference 'route_sha256) (digest (file->bytes route-path)))
(check-equal? (hash-ref completion-reference 'source_commit) pinned-game-commit)
(check-equal? (hash-ref completion-reference 'confusion_sha256)
              "6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789")
(for ([pin (in-list pinned-game-files)])
  (check-equal? (hash-ref (hash-ref completion-reference 'source_sha256) (string->symbol (car pin)))
                (cadr pin)))

(define (verify-completion-source name content)
  (define expected (assoc name pinned-game-files))
  (unless (and expected (equal? (cadr expected) (digest content)))
    (error 'm4-completion "pinned source changed: ~a" name)))

(define (excerpt text i)
  (substring text (max 0 (- i 45)) (min (string-length text) (+ i 90))))

(define (assert-game-output output evidence)
  (define expected (hash-ref evidence 'stdout))
  (check-equal? (digest (string->bytes/latin-1 expected)) (hash-ref evidence 'stdout_sha256))
  (define match (regexp-match-positions #rx"Welcome to Dungeon\\." output))
  (unless match (error 'm4-completion "original game banner is missing"))
  (define game (substring output (caar match)))
  (unless (equal? game expected)
    (define offset
      (or (for/first ([a (in-string game)] [b (in-string expected)] [i (in-naturals)]
                      #:unless (char=? a b)) i)
          (min (string-length game) (string-length expected))))
    (fail-check (format "transcript differs at character ~a\nactual ~s\nnative ~s"
                        offset (excerpt game offset) (excerpt expected offset)))))

(define (assert-completion-result output)
  (check-equal? (length (regexp-match* #rx"Your score would be 500 \\[total of 500 points\\]" output)) 2)
  (check-equal? (length (regexp-match* #rx"This score gives you the rank of Cheater\\." output)) 2)
  (check-true (string-suffix? output "Do you wish to leave the game? (Y is affirmative): \n")))
