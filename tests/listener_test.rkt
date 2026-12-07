#lang racket/base
(require rackunit
         racket/file
         racket/path
         racket/port
         "../mdl/listener.rkt")

(define (with-temp-dir proc)
  (define dir (make-temporary-directory "mdl-listener-test-~a"))
  (dynamic-wind
    void
    (lambda () (proc dir))
    (lambda () (delete-directory/files dir #:must-exist? #f))))

(test-case "persistent state and function invocation across evaluations"
  (with-temp-dir
    (lambda (dir)
      (define out (open-output-string))
      (define s (make-mdl-listener-session dir #:output-port out))
      (define r1 (mdl-listener-eval! s "<SETG X 41>"))
      (check-equal? (hash-ref r1 'status) "ok")
      (check-equal? (hash-ref r1 'results)
                    (list (hasheq 'value "41" 'type "FIX")))

      (define r2 (mdl-listener-eval! s "<+ ,X 1>"))
      (check-equal? (hash-ref r2 'status) "ok")
      (check-equal? (hash-ref r2 'results)
                    (list (hasheq 'value "42" 'type "FIX")))

      (define r3 (mdl-listener-eval! s "<DEFINE DOUBLE (N) <* .N 2>> <DOUBLE 21>"))
      (check-equal? (hash-ref r3 'status) "ok")
      (check-equal? (length (hash-ref r3 'results)) 2)
      (check-equal? (cadr (hash-ref r3 'results))
                    (hasheq 'value "42" 'type "FIX"))
      (mdl-listener-close! s))))

(test-case "output capture and historical PRIN1 serialization"
  (with-temp-dir
    (lambda (dir)
      (define out (open-output-string))
      (define s (make-mdl-listener-session dir #:output-port out))
      (define r-out (mdl-listener-eval! s "<PRINC \"hi\">"))
      (check-equal? (hash-ref r-out 'status) "ok")
      (check-equal? (get-output-string out) "hi")

      (define r-vals
        (mdl-listener-eval! s "T #FALSE () (1 2 3) [1 2] \"abc\" 7 1.5 FOO"))
      (check-equal? (hash-ref r-vals 'status) "ok")
      (define entries (hash-ref r-vals 'results))
      (check-equal? (map (lambda (e) (hash-ref e 'value)) entries)
                    '("T" "#FALSE ()" "(1 2 3)" "#<VECTOR>" "\"abc\"" "7" "#<FLOAT>" "FOO"))
      (check-equal? (map (lambda (e) (hash-ref e 'type)) entries)
                    '("ATOM" "FALSE" "LIST" "VECTOR" "STRING" "FIX" "FLOAT" "ATOM"))
      (mdl-listener-close! s))))

(test-case "reader and runtime errors preserve session"
  (with-temp-dir
    (lambda (dir)
      (define s (make-mdl-listener-session dir))
      (check-equal? (hash-ref (mdl-listener-eval! s "<SETG KEPT 99>") 'status) "ok")

      (define bad-parse (mdl-listener-eval! s "<+ 1" #:source-name "bad.mud"))
      (check-equal? (hash-ref bad-parse 'status) "error")
      (define parse-err (hash-ref bad-parse 'error))
      (check-equal? (hash-ref parse-err 'stage) "reader")
      (check-equal? (hash-ref parse-err 'code) "READER_ERROR")
      (check-equal? (hash-ref parse-err 'file) "bad.mud")

      (define bad-rt (mdl-listener-eval! s "<UNBOUND-HELPER 1>" #:source-name "rt.mud"))
      (check-equal? (hash-ref bad-rt 'status) "error")
      (define rt-err (hash-ref bad-rt 'error))
      (check-equal? (hash-ref rt-err 'stage) "runtime")
      (check-equal? (hash-ref rt-err 'code) "RUNTIME_ERROR")

      (define after (mdl-listener-eval! s ",KEPT"))
      (check-equal? (hash-ref after 'status) "ok")
      (check-equal? (hash-ref after 'results)
                    (list (hasheq 'value "99" 'type "FIX")))
      (mdl-listener-close! s))))

(test-case "mdl-listener-load! loads historical .mud, rejects #lang mdl and path escapes"
  (with-temp-dir
    (lambda (dir)
      (define hist-path (build-path dir "defs.mud"))
      (call-with-output-file hist-path
        (lambda (p)
          (display "<SETG LOADED-VAL 123>\n<DEFINE ADD-LOADED (X) <+ .X ,LOADED-VAL>>\n" p)))
      (define lang-path (build-path dir "modern.mdl"))
      (call-with-output-file lang-path
        (lambda (p)
          (display "#lang mdl\n<+ 1 2>\n" p)))

      (define s (make-mdl-listener-session dir))
      (define res-ok (mdl-listener-load! s "defs.mud"))
      (check-equal? (hash-ref res-ok 'status) "ok")

      (define res-call (mdl-listener-eval! s "<ADD-LOADED 7>"))
      (check-equal? (hash-ref res-call 'status) "ok")
      (check-equal? (hash-ref res-call 'results)
                    (list (hasheq 'value "130" 'type "FIX")))

      (define res-lang (mdl-listener-load! s "modern.mdl"))
      (check-equal? (hash-ref res-lang 'status) "unsupported")
      (check-equal? (hash-ref (hash-ref res-lang 'error) 'code) "UNSUPPORTED_MODE")

      (define res-escape (mdl-listener-load! s "../outside.mud"))
      (check-equal? (hash-ref res-escape 'status) "error")
      (check-equal? (hash-ref (hash-ref res-escape 'error) 'code) "PATH_ESCAPE")

      ;; Symlink pointing outside session root is also rejected before reading
      (with-temp-dir
        (lambda (outside-dir)
          (define secret-file (build-path outside-dir "secret.mdl"))
          (call-with-output-file secret-file
            (lambda (p) (display "#lang mdl\n<+ 1 2>\n" p)))
          (define link-path (build-path dir "escape-link.mdl"))
          (make-file-or-directory-link secret-file link-path)
          (define res-symlink (mdl-listener-load! s "escape-link.mdl"))
          (check-equal? (hash-ref res-symlink 'status) "error")
          (check-equal? (hash-ref (hash-ref res-symlink 'error) 'code) "PATH_ESCAPE")))

      (mdl-listener-close! s)
      (check-exn exn:fail? (lambda () (mdl-listener-eval! s "1"))))))

(test-case "incremental reader preserves partial side effects, % read-eval, offsets, and truncation"
  (with-temp-dir
    (lambda (dir)
      (define s (make-mdl-listener-session dir))

      ;; Incremental % read-time evaluation sees prior form's global mutation
      (define r-inc (mdl-listener-eval! s "<SETG K 10> %<+ ,K 5>"))
      (check-equal? (hash-ref r-inc 'status) "ok")
      (check-equal? (map (lambda (e) (hash-ref e 'value)) (hash-ref r-inc 'results))
                    '("10" "15"))

      ;; Incremental error ordering: first form executes and its result is returned
      (define r-part (mdl-listener-eval! s "<SETG KEPT-INC 77> <+ 1"
                                         #:source-name "sel.mud"
                                         #:line-offset 9
                                         #:column-offset 4))
      (check-equal? (hash-ref r-part 'status) "error")
      (check-equal? (hash-ref r-part 'results)
                    (list (hasheq 'value "77" 'type "FIX")))
      (define perr (hash-ref r-part 'error))
      (check-equal? (hash-ref perr 'stage) "reader")
      (check-equal? (hash-ref perr 'line) 10)

      ;; Side effect from form 1 persisted
      (check-equal? (hash-ref (car (hash-ref (mdl-listener-eval! s ",KEPT-INC") 'results)) 'value)
                    "77")

      ;; Oversized returned value is bounded/truncated
      (define r-trunc (mdl-listener-eval! s "\"abcdefghijklmnopqrstuvwxyz\"" #:max-value-bytes 10))
      (check-equal? (hash-ref r-trunc 'status) "ok")
      (define entry (car (hash-ref r-trunc 'results)))
      (check-true (hash-ref entry 'truncated #f))
      (check-true (<= (bytes-length (string->bytes/utf-8 (hash-ref entry 'value))) 13))
      (mdl-listener-close! s))))
