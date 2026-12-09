#lang racket/base
(require rackunit
         racket/file
         racket/port
         "../mdl/parser.rkt"
         "../mdl/compiler.rkt"
         "../mdl/loader.rkt"
         "../mdl/runtime/core.rkt")

(define (with-temp-dir proc)
  (define dir (make-temporary-directory "mdl-dbg-src-~a"))
  (dynamic-wind
    void
    (lambda () (proc dir))
    (lambda () (delete-directory/files dir #:must-exist? #f))))

(test-case "debug instrumentation preserves semantics and records source locations"
  (with-temp-dir
    (lambda (dir)
      (define src "<DEFINE FACT (N)\r\n  <COND (<L=? .N 1> 1)\r\n        (T <* .N <FACT <- .N 1>>>)>>\r\n<FACT 5>\r\n")
      (define nodes (parse-mdl src #:source "fact.mdl"))
      (define (run-compiled debug?)
        (define locs '())
        (define out (open-output-string))
        (define session (make-mdl-session dir #:output-port out))
        (define val
          (mdl-session-call-in-session
           session
           (lambda ()
             (parameterize ([current-mdl-compile-debug? debug?]
                            [current-mdl-compile-source "fact.mdl"]
                            [current-mdl-debug-hook
                             (and debug?
                                  (lambda (_ev loc)
                                    (set! locs (cons loc locs))))])
               (for/fold ([last #f]) ([f (in-list (compile-program nodes))])
                 (eval f))))))
        (values val (reverse locs)))

      (define-values (v-plain locs-plain) (run-compiled #f))
      (define-values (v-dbg locs-dbg) (run-compiled #t))
      (check-equal? v-plain 120)
      (check-equal? v-dbg 120)
      (check-equal? locs-plain '())
      (check-true (> (length locs-dbg) 5))
      (check-true (andmap (lambda (l) (eq? (mdl-source-loc-attribution l) 'original)) locs-dbg)))))

(test-case "dynamic EVAL emits 'dynamic attribution and FLOAD records multi-file locations"
  (with-temp-dir
    (lambda (dir)
      (call-with-output-file (build-path dir "lib.mud")
        (lambda (p) (display "<DEFINE ADD1 (X) <+ .X 1>>\n" p)))
      (call-with-output-file (build-path dir "main.mud")
        (lambda (p) (display "<FLOAD \"lib.mud\">\n<ADD1 41>\n<DEFMAC EV (X) .X>\n<EV '<+ 1 2>>\n" p)))

      (define locs '())
      (define exec-locs (make-hash))
      (define loaded '())
      (define session (make-mdl-session dir))
      (define res
        (parameterize ([current-mdl-compile-debug? #t]
                       [current-mdl-executable-locations exec-locs]
                       [current-mdl-load-observer (lambda (p) (set! loaded (cons p loaded)))]
                       [current-mdl-debug-hook (lambda (_ev loc) (set! locs (cons loc locs)))])
          (mdl-session-load! session "main.mud")))
      (check-equal? (hash-ref res 'status) "PASS")
      (check-true (>= (length loaded) 2))
      (check-true (ormap (lambda (l) (eq? (mdl-source-loc-attribution l) 'dynamic)) locs)))))
