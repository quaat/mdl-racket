#lang racket/base
;; Framed Content-Length UTF-8 JSON stdio native debugging protocol server (M6B.2).
(require json racket/port racket/string
         "capabilities.rkt" "debug.rkt")
(provide run-debug-protocol!)

(define MAX-HEADER-BYTES 16384)
(define MAX-FRAME-BYTES (* 4 1024 1024))
(define MAX-REQUEST-BYTES (* 1024 1024))
(define MAX-PENDING-INPUT-BYTES 65536)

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
  (let loop ([content-len #f] [header-bytes 0])
    (define line-bytes (read-bytes-line in 'any))
    (cond
      [(eof-object? line-bytes) 'eof]
      [else
       (define next-total (+ header-bytes (bytes-length line-bytes) 2))
       (cond
         [(> next-total MAX-HEADER-BYTES)
          (list 'header-too-large "HEADER_TOO_LARGE"
                (format "Frame header exceeds ~a-byte limit" MAX-HEADER-BYTES))]
         [(zero? (bytes-length line-bytes)) content-len]
         [else
          (define line (bytes->string/utf-8 line-bytes #\uFFFD))
          (define m (regexp-match #px"^Content-Length:\\s*([0-9]+)\\s*$" line))
          (if m
              (loop (string->number (cadr m)) next-total)
              (loop content-len next-total))])])))

(define (read-frame in)
  (define hdr (read-headers in))
  (cond
    [(eq? hdr 'eof) 'eof]
    [(and (pair? hdr) (eq? (car hdr) 'header-too-large))
     (list 'fatal-error (cadr hdr) (caddr hdr))]
    [(not (exact-nonnegative-integer? hdr))
     (list 'error "INVALID_FRAME" "Missing or invalid Content-Length header")]
    [(> hdr MAX-FRAME-BYTES)
     (list 'fatal-error "FRAME_TOO_LARGE"
           (format "Frame ~a bytes exceeds ~a limit" hdr MAX-FRAME-BYTES))]
    [(> hdr MAX-REQUEST-BYTES)
     (read-bytes hdr in)
     (list 'error "REQUEST_TOO_LARGE"
           (format "Request ~a bytes exceeds ~a limit" hdr MAX-REQUEST-BYTES))]
    [else
     (define body (read-bytes hdr in))
     (if (or (eof-object? body) (< (bytes-length body) hdr))
         'eof
         (with-handlers ([exn:fail? (lambda (e) (list 'error "INVALID_FRAME" (exn-message e)))])
           (define parsed (bytes->jsexpr body))
           (if (hash? parsed)
               (list 'ok parsed)
               (list 'error "INVALID_FRAME" "JSON payload must be an object"))))]))

(define (utf8-expected-length lead)
  (cond
    [(< lead #x80) 1]
    [(= (bitwise-and lead #xE0) #xC0) 2]
    [(= (bitwise-and lead #xF0) #xE0) 3]
    [(= (bitwise-and lead #xF8) #xF0) 4]
    [else 1]))

(define (split-complete-utf8 buf)
  (define len (bytes-length buf))
  (if (= len 0)
      (values #"" #"")
      (let loop ([i (- len 1)] [cont-count 0])
        (cond
          [(or (< i 0) (> cont-count 3)) (values buf #"")]
          [else
           (define b (bytes-ref buf i))
           (if (= (bitwise-and b #xC0) #x80)
               (loop (- i 1) (+ cont-count 1))
               (let ([expected (utf8-expected-length b)]
                     [avail (- len i)])
                 (if (< avail expected)
                     (values (subbytes buf 0 i) (subbytes buf i len))
                     (values buf #""))))]))))

(define (make-framed-output-port out sema stream-name)
  (define pending-box (box #""))
  (define pending-sema (make-semaphore 1))
  (define (emit-text! txt)
    (when (> (string-length txt) 0)
      (write-frame! out sema (hasheq 'event "output" 'stream stream-name 'text txt))))
  (define (flush-pending!)
    (define leftover
      (parameterize-break #f
        (call-with-semaphore pending-sema
          (lambda ()
            (define b (unbox pending-box))
            (set-box! pending-box #"")
            b))))
    (when (> (bytes-length leftover) 0)
      (emit-text! (bytes->string/utf-8 leftover #\uFFFD))))
  (define port
    (make-output-port
     stream-name
     always-evt
     (lambda (bstr start end _non-block? _break?)
       (define sub (subbytes bstr start end))
       (when (> (bytes-length sub) 0)
         (define complete
           (parameterize-break #f
             (call-with-semaphore pending-sema
               (lambda ()
                 (define combined (bytes-append (unbox pending-box) sub))
                 (define-values (head tail) (split-complete-utf8 combined))
                 (set-box! pending-box tail)
                 head))))
         (when (> (bytes-length complete) 0)
           (emit-text! (bytes->string/utf-8 complete #\uFFFD))))
       (- end start))
     flush-pending!))
  (values port flush-pending!))

(define (run-debug-protocol! [in (current-input-port)] [out (current-output-port)])
  (define write-sema (make-semaphore 1))
  (define ctrl (make-mdl-debug-controller))
  (define-values (framed-stdout flush-stdout!) (make-framed-output-port out write-sema "stdout"))
  (define-values (framed-stderr flush-stderr!) (make-framed-output-port out write-sema "stderr"))
  (define-values (pipe-in pipe-out) (make-pipe))

  (define (emit! obj) (write-frame! out write-sema obj))
  (define (reply-ok! id result) (emit! (hasheq 'id id 'ok #t 'result result)))
  (define (reply-err! id code msg)
    (emit! (hasheq 'id id 'ok #f 'error (hasheq 'code code 'message msg))))

  (define launch-config #f)
  (define worker-thread #f)
  (define worker-done-evt never-evt)

  (define (start-worker!)
    (define mode (hash-ref launch-config 'mode "lang-mdl"))
    (define root-dir (hash-ref launch-config 'rootDir))
    (define entry-file (hash-ref launch-config 'entryFile))
    (define stop-on-entry? (and (hash-ref launch-config 'stopOnEntry #f) #t))
    (define res-box (box #f))
    (set! worker-thread
          (thread
           (lambda ()
             (parameterize ([current-output-port framed-stdout]
                            [current-error-port framed-stderr]
                            [current-input-port pipe-in])
               (set-box! res-box
                         (debug-run-file!
                          ctrl mode root-dir entry-file
                          #:output-port framed-stdout
                          #:input-port pipe-in
                          #:stop-on-entry? stop-on-entry?
                          #:on-stopped
                          (lambda (reason gen _loc [msg #f])
                            (flush-stdout!)
                            (flush-stderr!)
                            (define ev (hasheq 'event "stopped" 'reason reason 'generation gen))
                            (emit! (if msg (hash-set ev 'message msg) ev)))
                          #:on-breakpoint-changed
                          (lambda (bp)
                            (emit! (hasheq 'event "breakpoint" 'breakpoint bp)))))))))
    (set! worker-done-evt
          (handle-evt worker-thread
                      (lambda (_)
                        (flush-stdout!)
                        (flush-stderr!)
                        (define res (or (unbox res-box) (hasheq 'status "terminated" 'exitCode 0)))
                        (set! worker-thread #f)
                        (set! worker-done-evt never-evt)
                        (emit! (hasheq 'event "exited" 'exitCode (hash-ref res 'exitCode 0)))
                        (emit! (hasheq 'event "terminated"))
                        'worker-done))))

  (define (dispatch! msg)
    (define id (hash-ref msg 'id ""))
    (define op (hash-ref msg 'op ""))
    (cond
      [(equal? op "initialize")
       (define proto (hash-ref msg 'protocolVersion "1.0"))
       (if (equal? proto "1.0")
           (begin
             (reply-ok! id (hasheq 'protocolVersion "1.0" 'capabilities (mdl-runtime-capabilities)))
             (emit! (hasheq 'event "initialized")))
           (reply-err! id "UNSUPPORTED_PROTOCOL" (format "Unsupported protocol version: ~a" proto)))]
      [(equal? op "capabilities")
       (reply-ok! id (mdl-runtime-capabilities))]
      [(equal? op "launch")
       (define mode (hash-ref msg 'mode "lang-mdl"))
       (define root-dir (hash-ref msg 'rootDir #f))
       (define entry-file (hash-ref msg 'entryFile #f))
       (cond
         [(not (and (string? root-dir) (string? entry-file)))
          (reply-err! id "INVALID_PARAMS" "launch requires string 'rootDir' and 'entryFile'")]
         [else
          (set! launch-config (hasheq 'mode mode
                                      'rootDir root-dir
                                      'entryFile entry-file
                                      'stopOnEntry (hash-ref msg 'stopOnEntry #f)))
          (reply-ok! id (hasheq 'launched #t))])]
      [(equal? op "setBreakpoints")
       (define src (hash-ref msg 'source #f))
       (define lines (hash-ref msg 'lines '()))
       (if (not (and (string? src) (list? lines)))
           (reply-err! id "INVALID_PARAMS" "setBreakpoints requires string 'source' and list 'lines'")
           (reply-ok! id (hasheq 'breakpoints (debug-set-breakpoints! ctrl src lines))))]
      [(equal? op "configurationDone")
       (cond
         [(not launch-config)
          (reply-err! id "NOT_LAUNCHED" "launch must be called before configurationDone")]
         [worker-thread
          (reply-err! id "ALREADY_RUNNING" "Debug target is already running")]
         [else
          (start-worker!)
          (reply-ok! id (hasheq 'started #t))])]
      [(member op '("continue" "stepIn" "stepOver" "stepOut"))
       (define mode-sym
         (cond
           [(equal? op "continue") 'continue]
           [(equal? op "stepIn") 'step-in]
           [(equal? op "stepOver") 'step-over]
           [else 'step-out]))
       (define resumed (debug-resume! ctrl mode-sym))
       (reply-ok! id (hasheq 'resumed resumed))
       (when resumed (emit! (hasheq 'event "continued")))]
      [(equal? op "pause")
       (debug-pause! ctrl)
       (reply-ok! id (hasheq 'pausedRequested #t))]
      [(equal? op "stackTrace")
       (define start (hash-ref msg 'startFrame 0))
       (define levels (hash-ref msg 'levels 50))
       (define res (debug-stack-trace ctrl start levels))
       (if (hash-has-key? res 'error)
           (reply-err! id (hash-ref res 'error) "Target is not paused")
           (reply-ok! id res))]
      [(equal? op "scopes")
       (define frame-id (hash-ref msg 'frameId #f))
       (if (not (exact-integer? frame-id))
           (reply-err! id "INVALID_PARAMS" "scopes requires integer 'frameId'")
           (let ([res (debug-scopes ctrl frame-id)])
             (if (hash-has-key? res 'error)
                 (reply-err! id (hash-ref res 'error) "Stale or invalid frameId")
                 (reply-ok! id res))))]
      [(equal? op "variables")
       (define var-ref (hash-ref msg 'variablesReference #f))
       (define start (hash-ref msg 'start 0))
       (define count (hash-ref msg 'count 100))
       (if (not (exact-integer? var-ref))
           (reply-err! id "INVALID_PARAMS" "variables requires integer 'variablesReference'")
           (let ([res (debug-variables ctrl var-ref start count)])
             (if (hash-has-key? res 'error)
                 (reply-err! id (hash-ref res 'error) "Stale or invalid variablesReference")
                 (reply-ok! id res))))]
      [(equal? op "inputResponse")
       (define data (hash-ref msg 'data ""))
       (define eof? (and (hash-ref msg 'eof #f) #t))
       (unless (port-closed? pipe-out)
         (when (and (string? data) (> (string-length data) 0) (<= (string-length data) MAX-PENDING-INPUT-BYTES))
           (write-string data pipe-out)
           (flush-output pipe-out))
         (when eof? (close-output-port pipe-out)))
       (reply-ok! id (hasheq 'accepted #t))]
      [(equal? op "terminate")
       (debug-terminate! ctrl)
       (when worker-thread
         (sync/timeout 2.0 worker-thread))
       (reply-ok! id (hasheq 'terminated #t))
       #f]
      [else
       (reply-err! id "UNKNOWN_OP" (format "Unknown debug operation: ~a" op))])
    (not (equal? op "terminate")))

  (let loop ()
    (define chosen (sync worker-done-evt in))
    (cond
      [(eq? chosen 'worker-done) (loop)]
      [else
       (define frame (read-frame in))
       (cond
         [(eq? frame 'eof)
          (debug-terminate! ctrl)
          (when worker-thread (sync/timeout 1.0 worker-thread))]
         [(eq? (car frame) 'fatal-error)
          (reply-err! "" (cadr frame) (caddr frame))
          (debug-terminate! ctrl)]
         [(eq? (car frame) 'error)
          (reply-err! "" (cadr frame) (caddr frame))
          (loop)]
         [else
          (when (dispatch! (cadr frame))
            (loop))])])))

(module+ main
  (run-debug-protocol!))
