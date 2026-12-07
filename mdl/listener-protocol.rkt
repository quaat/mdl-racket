#lang racket/base
;; Framed Content-Length UTF-8 JSON stdio protocol server for M6A.1.
(require json racket/port racket/string
         "capabilities.rkt" "listener.rkt")
(provide run-listener-protocol!)

(define MAX-FRAME-BYTES (* 4 1024 1024))
(define MAX-REQUEST-BYTES (* 1024 1024))

(define (write-frame! out sema obj)
  (define payload (jsexpr->bytes obj))
  (define header (string->bytes/utf-8 (format "Content-Length: ~a\r\n\r\n" (bytes-length payload))))
  (parameterize-break #f
    (call-with-semaphore sema
      (lambda ()
        (write-bytes header out)
        (write-bytes payload out)
        (flush-output out)))))

(define (read-headers in)
  (let loop ([content-len #f])
    (define line-bytes (read-bytes-line in 'any))
    (cond
      [(eof-object? line-bytes) 'eof]
      [(zero? (bytes-length line-bytes))
       content-len]
      [else
       (define line (bytes->string/utf-8 line-bytes #\uFFFD))
       (define m (regexp-match #px"^Content-Length:\\s*([0-9]+)\\s*$" line))
       (if m
           (loop (string->number (cadr m)))
           (loop content-len))])))

(define (read-frame in)
  (define len (read-headers in))
  (cond
    [(eq? len 'eof) 'eof]
    [(not (exact-nonnegative-integer? len))
     (list 'error "INVALID_FRAME" "Missing or invalid Content-Length header")]
    [(> len MAX-FRAME-BYTES)
     (list 'error "FRAME_TOO_LARGE" (format "Frame ~a bytes exceeds ~a limit" len MAX-FRAME-BYTES))]
    [(> len MAX-REQUEST-BYTES)
     (read-bytes len in)
     (list 'error "REQUEST_TOO_LARGE" (format "Request ~a bytes exceeds ~a limit" len MAX-REQUEST-BYTES))]
    [else
     (define body (read-bytes len in))
     (if (or (eof-object? body) (< (bytes-length body) len))
         'eof
         (with-handlers ([exn:fail?
                          (lambda (e)
                            (list 'error "INVALID_FRAME" (exn-message e)))])
           (define parsed (bytes->jsexpr body))
           (if (hash? parsed)
               (list 'ok parsed)
               (list 'error "INVALID_FRAME" "JSON payload must be an object"))))]))

(define (make-framed-output-port out sema stream-name current-req-box)
  (make-output-port
   stream-name
   always-evt
   (lambda (bstr start end _non-block? _break?)
     (define sub (subbytes bstr start end))
     (when (> (bytes-length sub) 0)
       (define txt (bytes->string/utf-8 sub #\uFFFD))
       (define req-id (unbox current-req-box))
       (define ev (hasheq 'event "output"
                          'stream stream-name
                          'text txt))
       (write-frame! out sema (if req-id (hash-set ev 'requestId req-id) ev)))
     (- end start))
   void))

(define (run-listener-protocol! root-dir [in (current-input-port)] [out (current-output-port)])
  (define write-sema (make-semaphore 1))
  (define current-req-box (box #f))
  (define-values (pipe-in pipe-out) (make-pipe))
  (define framed-stdout (make-framed-output-port out write-sema "stdout" current-req-box))
  (define framed-stderr (make-framed-output-port out write-sema "stderr" current-req-box))
  (define session (make-mdl-listener-session root-dir
                                             #:output-port framed-stdout
                                             #:input-port pipe-in))

  (define (emit-state! st)
    (write-frame! out write-sema (hasheq 'event "state" 'state st)))

  (define (reply-ok! id result)
    (write-frame! out write-sema (hasheq 'id id 'ok #t 'result result)))

  (define (reply-err! id code message)
    (write-frame! out write-sema
                  (hasheq 'id id 'ok #f 'error (hasheq 'code code 'message message))))

  (define worker-thread #f)
  (define worker-done-evt never-evt)

  (define (run-in-worker! id thunk)
    (set-box! current-req-box id)
    (emit-state! "evaluating")
    (define res-box (box #f))
    (set! worker-thread
          (thread
           (lambda ()
             (parameterize ([current-output-port framed-stdout]
                            [current-error-port framed-stderr])
               (set-box! res-box (thunk))))))
    (set! worker-done-evt
          (handle-evt worker-thread
                      (lambda (_)
                        (define res (unbox res-box))
                        (set! worker-thread #f)
                        (set! worker-done-evt never-evt)
                        (set-box! current-req-box #f)
                        (reply-ok! id (or res (hasheq 'status "interrupted" 'results '())))
                        (emit-state! "ready")
                        'worker-done))))

  (define (dispatch! msg)
    (define id (hash-ref msg 'id ""))
    (define op (hash-ref msg 'op ""))
    (cond
      [(equal? op "initialize")
       (define proto (hash-ref msg 'protocolVersion "1.0"))
       (if (equal? proto "1.0")
           (begin
             (reply-ok! id (hasheq 'protocolVersion "1.0"
                                   'capabilities (mdl-runtime-capabilities)))
             (emit-state! "ready"))
           (reply-err! id "UNSUPPORTED_PROTOCOL" (format "Unsupported protocol version: ~a" proto)))]
      [(equal? op "capabilities")
       (reply-ok! id (mdl-runtime-capabilities))]
      [(equal? op "evaluate")
       (define src (hash-ref msg 'source #f))
       (define src-name (hash-ref msg 'sourceName "<listener>"))
       (cond
         [worker-thread
          (reply-err! id "BUSY" "An evaluation is already in progress")]
         [(not (string? src))
          (reply-err! id "INVALID_PARAMS" "evaluate requires a string 'source' field")]
         [else
          (run-in-worker! id (lambda ()
                               (mdl-listener-eval! session src
                                                   #:source-name (if (string? src-name) src-name "<listener>"))))])]
      [(equal? op "load")
       (define rel-path (hash-ref msg 'path #f))
       (cond
         [worker-thread
          (reply-err! id "BUSY" "An evaluation is already in progress")]
         [(not (string? rel-path))
          (reply-err! id "INVALID_PARAMS" "load requires a string 'path' field")]
         [else
          (run-in-worker! id (lambda () (mdl-listener-load! session rel-path)))])]
      [(equal? op "interrupt")
       (when worker-thread
         (emit-state! "interrupting")
         (break-thread worker-thread))
       (reply-ok! id (hasheq 'interrupted (if worker-thread #t #f)))]
      [(equal? op "inputResponse")
       (define data (hash-ref msg 'data ""))
       (define eof? (hash-ref msg 'eof #f))
       (unless (port-closed? pipe-out)
         (when (and (string? data) (> (string-length data) 0))
           (write-string data pipe-out)
           (flush-output pipe-out))
         (when eof? (close-output-port pipe-out)))
       (reply-ok! id (hasheq 'accepted #t))]
      [(equal? op "shutdown")
       (when worker-thread
         (break-thread worker-thread)
         (sync/timeout 1.0 worker-thread))
       (mdl-listener-close! session)
       (reply-ok! id (hasheq 'stopped #t))
       (emit-state! "stopped")
       #f]
      [else
       (reply-err! id "UNKNOWN_OP" (format "Unknown operation: ~a" op))])
    (not (equal? op "shutdown")))

  (let loop ()
    ;; Wait either for worker completion or incoming bytes on stdin
    (define chosen (sync worker-done-evt in))
    (cond
      [(eq? chosen 'worker-done)
       (loop)]
      [else
       (define frame (read-frame in))
       (cond
         [(eq? frame 'eof)
          (when worker-thread (break-thread worker-thread))
          (mdl-listener-close! session)]
         [(eq? (car frame) 'error)
          (reply-err! "" (cadr frame) (caddr frame))
          (if (equal? (cadr frame) "FRAME_TOO_LARGE")
              (begin
                (when worker-thread (break-thread worker-thread))
                (mdl-listener-close! session))
              (loop))]
         [else
          (when (dispatch! (cadr frame))
            (loop))])])))

(module+ main
  (define argv (current-command-line-arguments))
  (define root-dir
    (if (> (vector-length argv) 0)
        (vector-ref argv 0)
        (path->string (current-directory))))
  (run-listener-protocol! root-dir))
