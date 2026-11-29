#lang racket/base
(require rackunit racket/file racket/list racket/runtime-path racket/string
         "m4_completion_support.rkt" "m4_scenario_runner.rkt"
         "../zork/game-command.rkt" "../zork/save-store.rkt")

(define-runtime-path launcher "../zork/cli.rkt")
(define commands (hash-ref route 'commands))
(define resumes (hash-ref route 'resumes))
(define points (map (lambda (cut) (hash-ref cut 'after)) resumes))
(define checkpoints (hash-ref (hash-ref completion-reference 'fresh) 'checkpoints))
(define captures (hash-ref completion-reference 'resumed))
(check-equal? points '(662 755))
(check-equal? (length captures) (add1 (length points)))
(define epochs (cons (hash-ref (hash-ref route 'clock) 'epoch)
                     (map (lambda (cut) (hash-ref cut 'next_epoch)) resumes)))
(define endpoints (append '(0) points (list (length commands))))

(define (run dir commands epoch evidence)
  (define input (build-path dir "player-input"))
  (define output (build-path dir "player-output"))
  (define errors (build-path dir "player-errors"))
  (call-with-output-file input #:exists 'truncate
    (lambda (port) (for ([cmd (in-list commands)]) (displayln cmd port))))
  (define env (environment-variables-copy (current-environment-variables)))
  (environment-variables-set! env #"TZ" #"UTC")
  (define process
    (call-with-input-file input
      (lambda (in)
        (call-with-output-file output #:exists 'truncate
          (lambda (out)
            (call-with-output-file errors #:exists 'truncate
              (lambda (err)
                (define-values (child _out _in _err)
                  (parameterize ([current-environment-variables env])
                    (subprocess out in err (find-executable-path "racket")
                                launcher "--game-save-dir" dir
                                "--fixed-clock" (number->string epoch) "--no-notice")))
                child)))))))
  (unless (sync/timeout 180 process)
    (subprocess-kill process #t)
    (subprocess-wait process)
    (error 'm4-completion-resume "child timed out at epoch ~a" epoch))
  (check-equal? (hash-ref evidence 'exit_status) 0)
  (check-equal? (subprocess-status process) 0 (file->string errors))
  (check-equal? (file->string errors) "")
  (define transcript (file->string output))
  (assert-game-output transcript evidence)
  transcript)

(define dir (make-temporary-file "mdl-completion-session-~a" 'directory))
(file-or-directory-permissions dir #o700)
(dynamic-wind
 void
 (lambda ()
   (define previous #f)
   (for ([start (in-list endpoints)] [end (in-list (cdr endpoints))]
         [epoch (in-list epochs)] [capture (in-list captures)] [i (in-naturals)])
     (define save? (< end (length commands)))
     (define inputs
       (append (if (zero? i) '() '("restore")) (take (drop commands start) (- end start))
               (if save? '("save" "quit" "y") '())))
     (define transcript (run dir inputs epoch capture))
     (check-equal? (length (regexp-match* #rx">Restored\\.\n" transcript)) (if (zero? i) 0 1))
     (define image (load-slot dir game-image-slot))
     (cond
       [save?
        (check-equal? (length (regexp-match* #rx">Saving\\.\n" transcript)) 1)
        (check-not-equal? image previous)
        (define expected (findf (lambda (cp) (= end (hash-ref cp 'turn))) checkpoints))
        (define v (hash-ref (game-image-validate image) 'verification))
        (define state (hash-ref v 'state))
        (for ([key (in-list '(here aobjs raw_score ascore deaths lamp_olight))])
          (check-equal? (hash-ref state key) (strip-trailers (hash-ref expected key))
                        (format "SAVE state after command ~a field ~a" end key)))
        (check-equal? (hash-ref v 'moves) (+ i 1 (string->number (hash-ref expected 'moves))))]
       [else
        (check-equal? (length (regexp-match* #rx">Saving\\.\n" transcript)) 0)
        (check-equal? image previous)
        (assert-completion-result transcript)])
     (set! previous image)))
 (lambda () (delete-directory/files dir)))
