#lang racket/base
;; Persistent host-side MDL listener session API (M6A.1, built on mdl/loader).
(require racket/file racket/path racket/string
         "parser.rkt" "compiler.rkt" "loader.rkt" "runtime/core.rkt")
(provide make-mdl-listener-session mdl-listener-session?
         mdl-listener-session-core
         mdl-listener-eval! mdl-listener-load! mdl-listener-close!)

(struct mdl-listener-session (core root [closed? #:mutable]) #:transparent)

(define (canonical-path p)
  (define complete (simplify-path (path->complete-path p) #f))
  (with-handlers ([exn:fail? (lambda (_e) complete)])
    (normalize-path complete)))

(define (make-mdl-listener-session source-root
                                   #:output-port [output-port #f]
                                   #:input-port [input-port #f])
  (define canonical-root (canonical-path source-root))
  (define core (make-mdl-session source-root
                                 #:output-port output-port
                                 #:input-port input-port))
  (mdl-listener-session core canonical-root #f))

(define (mdl-listener-close! session)
  (unless (mdl-listener-session? session)
    (raise-argument-error 'mdl-listener-close! "mdl-listener-session?" session))
  (set-mdl-listener-session-closed?! session #t))

(define DEFAULT-MAX-VALUE-BYTES 262144)

(define (truncate-utf8-string s max-bytes)
  (define bstr (string->bytes/utf-8 s))
  (if (<= (bytes-length bstr) max-bytes)
      (values s #f)
      (let loop ([end (min (string-length s) max-bytes)])
        (define sub (substring s 0 end))
        (if (<= (bytes-length (string->bytes/utf-8 sub)) max-bytes)
            (values (string-append sub "...") #t)
            (loop (max 0 (quotient (* end 3) 4)))))))

(define (eval-result-entry val [max-value-bytes DEFAULT-MAX-VALUE-BYTES])
  (define type-str (format "~a" (mdl-type-name val)))
  (define raw-str
    (with-handlers ([exn:fail? (lambda (_e) (format "#<~a>" type-str))])
      (mdl-value->prin1-string val)))
  (define-values (value-str truncated?) (truncate-utf8-string raw-str max-value-bytes))
  (define base (hasheq 'value value-str 'type type-str))
  (if truncated? (hash-set base 'truncated #t) base))

(define (with-adjusted-loc base line col line-offset column-offset)
  (cond
    [(exact-integer? line)
     (define adj-line (+ line line-offset))
     (define adj-col
       (if (exact-integer? col)
           (if (= line 1) (+ col column-offset) col)
           1))
     (hash-set (hash-set base 'line adj-line) 'column adj-col)]
    [else base]))

(define (mdl-listener-eval! session source
                            #:source-name [source-name "<listener>"]
                            #:line-offset [line-offset 0]
                            #:column-offset [column-offset 0]
                            #:max-value-bytes [max-value-bytes DEFAULT-MAX-VALUE-BYTES])
  (unless (mdl-listener-session? session)
    (raise-argument-error 'mdl-listener-eval! "mdl-listener-session?" session))
  (unless (string? source)
    (raise-argument-error 'mdl-listener-eval! "string?" source))
  (when (mdl-listener-session-closed? session)
    (error 'mdl-listener-eval! "listener session is closed"))

  (define core (mdl-listener-session-core session))
  (mdl-session-call-in-session
   core
   (lambda ()
     (define (read-eval percent-node)
       (define value (eval (compile-expression (mdl-node-value percent-node))))
       (mdl-node 'read-value (mdl-register-read-value! value)
                 (mdl-node-line percent-node) (mdl-node-column percent-node)))
     (define next-node
       (make-mdl-node-reader source #:source source-name #:read-eval read-eval))
     (define results '())
     (define err #f)
     (define interrupted? #f)
     (define quit? #f)
     (let loop ()
       (unless (or err interrupted? quit?)
         (define node #f)
         (with-handlers ([exn:break?
                          (lambda (_e)
                            (set! interrupted? #t))]
                         [exn:fail:mdl-reader?
                          (lambda (e)
                            (set! err
                                  (with-adjusted-loc
                                   (hasheq 'stage "reader"
                                           'code "READER_ERROR"
                                           'message (exn-message e)
                                           'file source-name)
                                   (exn:fail:mdl-reader-line e)
                                   (exn:fail:mdl-reader-column e)
                                   line-offset
                                   column-offset)))]
                         [exn:fail?
                          (lambda (e)
                            (set! err
                                  (hasheq 'stage "reader"
                                          'code "READER_ERROR"
                                          'message (exn-message e)
                                          'file source-name)))])
           (set! node (next-node)))
         (when (and node (not err) (not interrupted?) (not quit?))
           (with-handlers ([exn:break?
                            (lambda (_e)
                              (set! interrupted? #t))]
                           [mdl-quit-signal?
                            (lambda (_q)
                              (set! quit? #t))]
                           [exn:fail:mdl-compiler?
                            (lambda (e)
                              (define cnode (exn:fail:mdl-compiler-node e))
                              (set! err
                                    (with-adjusted-loc
                                     (hasheq 'stage "compiler"
                                             'code "COMPILER_ERROR"
                                             'message (exn-message e)
                                             'file source-name)
                                     (and cnode (mdl-node-line cnode))
                                     (and cnode (mdl-node-column cnode))
                                     line-offset
                                     column-offset)))]
                           [exn:fail?
                            (lambda (e)
                              (set! err
                                    (with-adjusted-loc
                                     (hasheq 'stage "runtime"
                                             'code "RUNTIME_ERROR"
                                             'message (exn-message e)
                                             'file source-name)
                                     (mdl-node-line node)
                                     (mdl-node-column node)
                                     line-offset
                                     column-offset)))])
             (define compiled (compile-expression node))
             (define val (eval compiled))
             (set! results (cons (eval-result-entry val max-value-bytes) results)))
           (loop))))
     (cond
       [interrupted?
        (hasheq 'status "interrupted"
                'results (reverse results)
                'error (hasheq 'stage "runtime"
                               'code "INTERRUPTED"
                               'message "Evaluation interrupted"))]
       [err
        (hasheq 'status "error"
                'results (reverse results)
                'error err)]
       [quit?
        (hasheq 'status "ok"
                'results (reverse results)
                'quit #t)]
       [else
        (hasheq 'status "ok"
                'results (reverse results))]))))

(define (lang-mdl-file? full-path)
  (call-with-input-file* full-path
    (lambda (in)
      (define line (read-line in 'any))
      (and (string? line)
           (regexp-match? #px"^\\s*#lang\\s+mdl(\\s|$)" line)))))

(define (path-within-root? root-path target-path)
  (define root-parts (explode-path (canonical-path root-path)))
  (define target-parts (explode-path (canonical-path target-path)))
  (and (>= (length target-parts) (length root-parts))
       (let loop ([rp root-parts] [tp target-parts])
         (cond
           [(null? rp) #t]
           [(equal? (car rp) (car tp)) (loop (cdr rp) (cdr tp))]
           [else #f]))))

(define (mdl-listener-load! session rel-path #:source-root [root #f])
  (unless (mdl-listener-session? session)
    (raise-argument-error 'mdl-listener-load! "mdl-listener-session?" session))
  (when (mdl-listener-session-closed? session)
    (error 'mdl-listener-load! "listener session is closed"))
  (define core (mdl-listener-session-core session))
  (define session-root
    (if root
        (canonical-path root)
        (mdl-listener-session-root session)))
  (define full-path (canonical-path (path->complete-path rel-path session-root)))
  (cond
    [(not (path-within-root? session-root full-path))
     (hasheq 'status "error"
             'results '()
             'error (hasheq 'stage "loader"
                            'code "PATH_ESCAPE"
                            'message (format "Path escapes session root: ~a" rel-path)
                            'file rel-path))]
    [(and (file-exists? full-path) (lang-mdl-file? full-path))
     (hasheq 'status "unsupported"
             'results '()
             'error (hasheq 'stage "loader"
                            'code "UNSUPPORTED_MODE"
                            'message "Loading #lang mdl modules into a persistent session is not supported in M6A; use Run Current File or historical FLOAD files."
                            'file rel-path))]
    [else
     (with-handlers ([exn:break?
                      (lambda (_e)
                        (hasheq 'status "interrupted"
                                'results '()
                                'error (hasheq 'stage "loader"
                                               'code "INTERRUPTED"
                                               'message "File load interrupted")))]
                     [exn:fail?
                      (lambda (e)
                        (hasheq 'status "error"
                                'results '()
                                'error (hasheq 'stage "loader"
                                               'code "RUNTIME_ERROR"
                                               'message (exn-message e)
                                               'file rel-path)))])
       (define res (mdl-session-load! core rel-path))
       (define failure (hash-ref res 'failure #f))
       (if (equal? (hash-ref res 'status "FAIL") "FAIL")
           (hasheq 'status "error"
                   'results '()
                   'error (if (hash? failure)
                              (hasheq 'stage (format "~a" (hash-ref failure 'stage "loader"))
                                      'code "RUNTIME_ERROR"
                                      'message (format "~a" (hash-ref failure 'exception "Load failed"))
                                      'file (format "~a" (hash-ref failure 'file rel-path)))
                              (hasheq 'stage "loader"
                                      'code "RUNTIME_ERROR"
                                      'message "Load failed"
                                      'file rel-path)))
           (hasheq 'status "ok"
                   'results '()
                   'completedExpressions (hash-ref res 'completed_expressions 0))))]))
