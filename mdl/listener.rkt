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

(define (eval-result-entry val)
  (define type-str (format "~a" (mdl-type-name val)))
  (define value-str
    (with-handlers ([exn:fail? (lambda (_e) (format "#<~a>" type-str))])
      (mdl-value->prin1-string val)))
  (hasheq 'value value-str
          'type type-str))

(define (mdl-listener-eval! session source #:source-name [source-name "<listener>"])
  (unless (mdl-listener-session? session)
    (raise-argument-error 'mdl-listener-eval! "mdl-listener-session?" session))
  (unless (string? source)
    (raise-argument-error 'mdl-listener-eval! "string?" source))
  (when (mdl-listener-session-closed? session)
    (error 'mdl-listener-eval! "listener session is closed"))

  (define core (mdl-listener-session-core session))
  (define nodes #f)
  (define parse-err #f)
  (with-handlers ([exn:fail:mdl-reader?
                   (lambda (e)
                     (set! parse-err
                           (hasheq 'stage "reader"
                                   'code "READER_ERROR"
                                   'message (exn-message e)
                                   'file source-name
                                   'line (exn:fail:mdl-reader-line e)
                                   'column (exn:fail:mdl-reader-column e))))]
                  [exn:fail?
                   (lambda (e)
                     (set! parse-err
                           (hasheq 'stage "reader"
                                   'code "READER_ERROR"
                                   'message (exn-message e)
                                   'file source-name)))])
    (set! nodes (parse-mdl source #:source source-name)))

  (cond
    [parse-err
     (hasheq 'status "error"
             'results '()
             'error parse-err)]
    [else
     (mdl-session-call-in-session
      core
      (lambda ()
        (define results '())
        (define err #f)
        (define interrupted? #f)
        (define quit? #f)
        (let loop ([rest nodes])
          (unless (or (null? rest) err interrupted? quit?)
            (define node (car rest))
            (with-handlers ([exn:break?
                             (lambda (_e)
                               (set! interrupted? #t))]
                            [mdl-quit-signal?
                             (lambda (_q)
                               (set! quit? #t))]
                            [exn:fail?
                             (lambda (e)
                               (define base
                                 (hasheq 'stage "runtime"
                                         'code "RUNTIME_ERROR"
                                         'message (exn-message e)
                                         'file source-name))
                               (set! err
                                     (if (mdl-node-line node)
                                         (hash-set (hash-set base 'line (mdl-node-line node))
                                                   'column (or (mdl-node-column node) 1))
                                         base)))])
              (define compiled (compile-expression node))
              (define val (eval compiled))
              (set! results (cons (eval-result-entry val) results)))
            (loop (cdr rest))))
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
                   'results (reverse results))])))]))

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
