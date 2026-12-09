#lang racket/base
;; Framed Content-Length UTF-8 JSON stdio protocol server for M6A.1 / M6A.4.
(require json racket/port racket/string
         "capabilities.rkt" "listener.rkt")
(provide run-listener-protocol!)

(define MAX-HEADER-BYTES 16384)
(define MAX-FRAME-BYTES (* 4 1024 1024))
(define MAX-REQUEST-BYTES (* 1024 1024))
(define MAX-RESULT-VALUE-BYTES 262144)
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
         [(zero? (bytes-length line-bytes))
          content-len]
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
         (with-handlers ([exn:fail?
                          (lambda (e)
                            (list 'error "INVALID_FRAME" (exn-message e)))])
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
          [(or (< i 0) (> cont-count 3))
           (values buf #"")]
          [else
           (define b (bytes-ref buf i))
           (if (= (bitwise-and b #xC0) #x80)
               (loop (- i 1) (+ cont-count 1))
               (let ([expected (utf8-expected-length b)]
                     [avail (- len i)])
                 (if (< avail expected)
                     (values (subbytes buf 0 i) (subbytes buf i len))
                     (values buf #""))))]))))

(define (make-framed-output-port out sema stream-name current-req-box)
  (define pending-box (box #""))
  (define pending-sema (make-semaphore 1))
  (define (emit-text! txt)
    (when (> (string-length txt) 0)
      (define req-id (unbox current-req-box))
      (define ev (hasheq 'event "output"
                         'stream stream-name
                         'text txt))
      (write-frame! out sema (if req-id (hash-set ev 'requestId req-id) ev))))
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

(define (make-session-input-port out write-sema current-req-box emit-state!)
  (define state-sema (make-semaphore 1))
  (define notify-sema (make-semaphore 0))
  (define pending-bytes #"")
  (define eof-flag #f)
  (define waiting-flag #f)

  (define (drain-notify!)
    (let loop ()
      (when (semaphore-try-wait? notify-sema)
        (loop))))

  (define (reset-input!)
    (parameterize-break #f
      (call-with-semaphore state-sema
        (lambda ()
          (set! pending-bytes #"")
          (set! eof-flag #f)
          (set! waiting-flag #f)
          (drain-notify!)))))

  (define (push-input! data-bytes new-eof?)
    (parameterize-break #f
      (call-with-semaphore state-sema
        (lambda ()
          (cond
            [(> (+ (bytes-length pending-bytes) (bytes-length data-bytes))
                MAX-PENDING-INPUT-BYTES)
             #f]
            [else
             (when (> (bytes-length data-bytes) 0)
               (set! pending-bytes (bytes-append pending-bytes data-bytes)))
             (when new-eof?
               (set! eof-flag #t))
             (semaphore-post notify-sema)
             #t])))))

  (define (read-proc bstr)
    (let loop ()
      (define action
        (parameterize-break #f
          (call-with-semaphore state-sema
            (lambda ()
              (cond
                [(> (bytes-length pending-bytes) 0)
                 (define n (min (bytes-length bstr) (bytes-length pending-bytes)))
                 (bytes-copy! bstr 0 pending-bytes 0 n)
                 (set! pending-bytes (subbytes pending-bytes n))
                 (define was-waiting waiting-flag)
                 (set! waiting-flag #f)
                 (list 'bytes n was-waiting)]
                [eof-flag
                 (define was-waiting waiting-flag)
                 (set! waiting-flag #f)
                 (list 'eof was-waiting)]
                [else
                 (define should-emit (not waiting-flag))
                 (set! waiting-flag #t)
                 (list 'wait should-emit)])))))
      (case (car action)
        [(bytes)
         (when (caddr action)
           (emit-state! "evaluating"))
         (cadr action)]
        [(eof)
         (when (cadr action)
           (emit-state! "evaluating"))
         eof]
        [(wait)
         (when (cadr action)
           (define req-id (unbox current-req-box))
           (define ev (hasheq 'event "waitingForInput"))
           (write-frame! out write-sema (if req-id (hash-set ev 'requestId req-id) ev))
           (emit-state! "waiting-for-input"))
         (sync/enable-break notify-sema)
         (loop)])))

  (define port (make-input-port 'listener-input read-proc #f void))
  (values port reset-input! push-input!))

(define (run-listener-protocol! root-dir [in (current-input-port)] [out (current-output-port)])
  (define write-sema (make-semaphore 1))
  (define current-req-box (box #f))

  (define (emit-state! st)
    (write-frame! out write-sema (hasheq 'event "state" 'state st)))

  (define-values (framed-stdout flush-stdout!)
    (make-framed-output-port out write-sema "stdout" current-req-box))
  (define-values (framed-stderr flush-stderr!)
    (make-framed-output-port out write-sema "stderr" current-req-box))
  (define-values (session-stdin reset-input! push-input!)
    (make-session-input-port out write-sema current-req-box emit-state!))

  (define session (make-mdl-listener-session root-dir
                                             #:output-port framed-stdout
                                             #:input-port session-stdin))

  (define (reply-ok! id result)
    (write-frame! out write-sema (hasheq 'id id 'ok #t 'result result)))

  (define (reply-err! id code message)
    (write-frame! out write-sema
                  (hasheq 'id id 'ok #f 'error (hasheq 'code code 'message message))))

  (define worker-req-ch (make-channel))
  (define worker-done-ch (make-channel))
  (define worker-busy? #f)
  (define worker-thread
    (thread
     (lambda ()
       (parameterize-break #f
         (let loop ()
           (define item (channel-get worker-req-ch))
           (when item
             (define id (car item))
             (define thunk (cdr item))
             ;; Drain any stray break queued after the previous evaluation finished
             (with-handlers ([exn:break? (lambda (_e) (void))])
               (parameterize-break #t (void)))
             (define res
               (with-handlers ([exn:break?
                                (lambda (_e)
                                  (hasheq 'status "interrupted"
                                          'results '()
                                          'error (hasheq 'stage "runtime"
                                                         'code "INTERRUPTED"
                                                         'message "Evaluation interrupted")))])
                 (parameterize-break #t
                   (parameterize ([current-output-port framed-stdout]
                                  [current-error-port framed-stderr]
                                  [current-input-port session-stdin])
                     (thunk)))))
             (channel-put worker-done-ch (cons id res))
             (loop)))))))

  (define (stop-worker!)
    (when worker-busy?
      (break-thread worker-thread))
    (sync/timeout 0.2 (thread-dead-evt worker-thread))
    (unless (thread-dead? worker-thread)
      (sync/timeout 0.5 (channel-put-evt worker-req-ch #f)))
    (sync/timeout 0.5 (thread-dead-evt worker-thread)))

  (define (run-in-worker! id thunk)
    (reset-input!)
    (set-box! current-req-box id)
    (set! worker-busy? #t)
    (emit-state! "evaluating")
    (channel-put worker-req-ch (cons id thunk)))

  (define worker-done-evt
    (handle-evt worker-done-ch
                (lambda (pair)
                  (define id (car pair))
                  (define res (cdr pair))
                  (flush-stdout!)
                  (flush-stderr!)
                  (reset-input!)
                  (set! worker-busy? #f)
                  (set-box! current-req-box #f)
                  (reply-ok! id (or res (hasheq 'status "interrupted" 'results '())))
                  (emit-state! "ready")
                  'worker-done)))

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
       (define desc (hash-ref msg 'sourceDescriptor #f))
       (define raw-name
         (or (and (hash? desc) (hash-ref desc 'sourceName #f))
             (hash-ref msg 'sourceName "<listener>")))
       (define src-name (if (string? raw-name) raw-name "<listener>"))
       (define start-line (and (hash? desc) (hash-ref desc 'startLine #f)))
       (define start-col (and (hash? desc) (hash-ref desc 'startColumn #f)))
       (define line-offset (if (and (exact-integer? start-line) (> start-line 1)) (- start-line 1) 0))
       (define col-offset (if (and (exact-integer? start-col) (> start-col 1)) (- start-col 1) 0))
       (cond
         [worker-busy?
          (reply-err! id "BUSY" "An evaluation is already in progress")]
         [(not (string? src))
          (reply-err! id "INVALID_PARAMS" "evaluate requires a string 'source' field")]
         [else
          (run-in-worker! id (lambda ()
                               (mdl-listener-eval! session src
                                                   #:source-name src-name
                                                   #:line-offset line-offset
                                                   #:column-offset col-offset
                                                   #:max-value-bytes MAX-RESULT-VALUE-BYTES)))])]
      [(equal? op "load")
       (define rel-path (hash-ref msg 'path #f))
       (cond
         [worker-busy?
          (reply-err! id "BUSY" "An evaluation is already in progress")]
         [(not (string? rel-path))
          (reply-err! id "INVALID_PARAMS" "load requires a string 'path' field")]
         [else
          (run-in-worker! id (lambda () (mdl-listener-load! session rel-path)))])]
      [(equal? op "interrupt")
       (when worker-busy?
         (emit-state! "interrupting")
         (break-thread worker-thread))
       (reply-ok! id (hasheq 'interrupted (if worker-busy? #t #f)))]
      [(equal? op "inputResponse")
       (define active-req (unbox current-req-box))
       (define req-id (hash-ref msg 'requestId #f))
       (define data (hash-ref msg 'data ""))
       (define eof? (and (hash-ref msg 'eof #f) #t))
       (cond
         [(not worker-busy?)
          (reply-err! id "NOT_WAITING_FOR_INPUT" "No active evaluation to receive input")]
         [(and req-id (not (equal? req-id active-req)))
          (reply-err! id "STALE_REQUEST_ID" "inputResponse requestId does not match active evaluation")]
         [(not (string? data))
          (reply-err! id "INVALID_PARAMS" "inputResponse requires a string 'data' field")]
         [else
          (define data-bytes (string->bytes/utf-8 data))
          (if (push-input! data-bytes eof?)
              (reply-ok! id (hasheq 'accepted #t))
              (reply-err! id "INPUT_BUFFER_FULL"
                          (format "Pending input exceeds ~a-byte limit" MAX-PENDING-INPUT-BYTES)))])]
      [(equal? op "shutdown")
       (stop-worker!)
       (mdl-listener-close! session)
       (reply-ok! id (hasheq 'stopped #t))
       (emit-state! "stopped")
       #f]
      [else
       (reply-err! id "UNKNOWN_OP" (format "Unknown operation: ~a" op))])
    (not (equal? op "shutdown")))

  (let loop ()
    (define chosen (sync (if worker-busy? worker-done-evt never-evt) in))
    (cond
      [(eq? chosen 'worker-done)
       (loop)]
      [else
       (define frame (read-frame in))
       (cond
         [(eq? frame 'eof)
          (stop-worker!)
          (mdl-listener-close! session)]
         [(eq? (car frame) 'fatal-error)
          (reply-err! "" (cadr frame) (caddr frame))
          (stop-worker!)
          (mdl-listener-close! session)]
         [(eq? (car frame) 'error)
          (reply-err! "" (cadr frame) (caddr frame))
          (loop)]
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
