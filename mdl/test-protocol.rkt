#lang racket/base
;; Framed Content-Length UTF-8 JSON local-stdio native testing protocol server (M7.1).
(require json racket/port racket/string
         "test.rkt")

(provide TEST-PROTOCOL-VERSION
         MAX-HEADER-BYTES
         MAX-REQUEST-BYTES
         MAX-FRAME-BYTES
         MAX-OUTPUT-BYTES
         MAX-OUTPUT-EVENTS
         make-bounded-output-port
         run-test-protocol!)

(define TEST-PROTOCOL-VERSION "1.0")
(define MAX-HEADER-BYTES 16384)
(define MAX-REQUEST-BYTES (* 1024 1024))
(define MAX-FRAME-BYTES (* 4 1024 1024))
(define MAX-OUTPUT-BYTES 262144)
(define MAX-OUTPUT-EVENTS 4096)

(struct exn:mdl-protocol-frame-too-large (message) #:transparent)

(define (write-frame! out sema obj)
  (define payload (jsexpr->bytes obj))
  (when (> (bytes-length payload) MAX-FRAME-BYTES)
    (define msg (format "Outbound frame ~a bytes exceeds ~a limit"
                        (bytes-length payload) MAX-FRAME-BYTES))
    (define err-payload
      (jsexpr->bytes
       (hasheq 'event "error"
               'code "FRAME_TOO_LARGE"
               'message msg)))
    (define err-hdr (string->bytes/utf-8 (format "Content-Length: ~a\r\n\r\n" (bytes-length err-payload))))
    (parameterize-break #f
      (call-with-semaphore sema
        (lambda ()
          (write-bytes err-hdr out)
          (write-bytes err-payload out)
          (flush-output out))))
    (raise (exn:mdl-protocol-frame-too-large msg)))
  (define header (string->bytes/utf-8 (format "Content-Length: ~a\r\n\r\n" (bytes-length payload))))
  (parameterize-break #f
    (call-with-semaphore sema
      (lambda ()
        (write-bytes header out)
        (write-bytes payload out)
        (flush-output out)))))

(define (read-bounded-header-line in remaining-bytes)
  ;; Read one header line byte-by-byte without ever buffering beyond remaining-bytes.
  ;; Returns (values status line-bytes consumed-bytes), where status is 'ok, 'eof, or 'too-large.
  (let loop ([acc '()] [n 0] [saw-cr? #f])
    (define b (read-byte in))
    (cond
      [(eof-object? b)
       (if (zero? n)
           (values 'eof #"" 0)
           (values 'incomplete-eof (list->bytes (reverse acc)) n))]
      [else
       (define next-n (+ n 1))
       (cond
         [(> next-n remaining-bytes)
          (values 'too-large #"" next-n)]
         [(= b 10) ; #\newline
          (define trimmed (if (and saw-cr? (pair? acc)) (cdr acc) acc))
          (values 'ok (list->bytes (reverse trimmed)) next-n)]
         [else
          (loop (cons b acc) next-n (= b 13))])])))

(define (read-headers in)
  (let loop ([content-len #f] [header-bytes 0])
    (define-values (st line-bytes consumed)
      (read-bounded-header-line in (- MAX-HEADER-BYTES header-bytes)))
    (define next-total (+ header-bytes consumed))
    (cond
      [(eq? st 'too-large)
       (list 'fatal-error "HEADER_TOO_LARGE"
             (format "Frame header exceeds ~a-byte limit" MAX-HEADER-BYTES))]
      [(eq? st 'incomplete-eof)
       (list 'fatal-error "UNEXPECTED_EOF" "Unexpected EOF while reading frame header")]
      [(eq? st 'eof)
       (if (zero? header-bytes)
           'eof
           (list 'fatal-error "UNEXPECTED_EOF" "Unexpected EOF while reading frame header"))]
      [(zero? (bytes-length line-bytes))
       content-len]
      [else
       (define line
         (with-handlers ([exn:fail? (lambda (_e) #f)])
           (bytes->string/utf-8 line-bytes)))
       (if (not line)
           (list 'fatal-error "INVALID_FRAME" "Invalid UTF-8 in frame header")
           (let ([m (regexp-match #px"^Content-Length:\\s*([0-9]+)\\s*$" line)])
             (if m
                 (if content-len
                     (list 'fatal-error "INVALID_FRAME" "Duplicate Content-Length header")
                     (loop (string->number (cadr m)) next-total))
                 (loop content-len next-total))))])))

(define (read-frame in)
  (define hdr (read-headers in))
  (cond
    [(eq? hdr 'eof) 'eof]
    [(and (pair? hdr) (eq? (car hdr) 'fatal-error)) hdr]
    [(not (exact-nonnegative-integer? hdr))
     (list 'fatal-error "INVALID_FRAME" "Missing or invalid Content-Length header")]
    [(> hdr MAX-FRAME-BYTES)
     (list 'fatal-error "FRAME_TOO_LARGE"
           (format "Frame ~a bytes exceeds ~a limit" hdr MAX-FRAME-BYTES))]
    [(> hdr MAX-REQUEST-BYTES)
     (list 'fatal-error "REQUEST_TOO_LARGE"
           (format "Request ~a bytes exceeds ~a limit" hdr MAX-REQUEST-BYTES))]
    [else
     (define body (read-bytes hdr in))
     (if (or (eof-object? body) (< (bytes-length body) hdr))
         (list 'fatal-error "UNEXPECTED_EOF" "Unexpected EOF while reading frame body")
         (with-handlers ([exn:fail?
                          (lambda (e)
                            (list 'fatal-error "INVALID_FRAME" (exn-message e)))])
           ;; Validate strict UTF-8 before JSON parsing
           (bytes->string/utf-8 body)
           (define parsed (bytes->jsexpr body))
           (if (hash? parsed)
               (list 'ok parsed)
               (list 'fatal-error "INVALID_FRAME" "JSON payload must be an object"))))]))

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

(define (make-bounded-output-port protocol-out write-sema stream-name req-id-box
                                  total-bytes-box truncated?-box
                                  [state-sema (make-semaphore 1)]
                                  [event-count-box (box 0)])
  (define pending #"")
  (define (emit-text! bstr)
    (when (> (bytes-length bstr) 0)
      (define frame-to-send #f)
      (call-with-semaphore state-sema
        (lambda ()
          (define used (unbox total-bytes-box))
          (define evs (unbox event-count-box))
          (define remaining (max 0 (- MAX-OUTPUT-BYTES used)))
          (cond
            [(or (<= remaining 0) (>= evs MAX-OUTPUT-EVENTS))
             (set-box! truncated?-box #t)]
            [(<= (bytes-length bstr) remaining)
             (set-box! total-bytes-box (+ used (bytes-length bstr)))
             (set-box! event-count-box (+ evs 1))
             (set! frame-to-send
                   (hasheq 'event "output"
                           'requestId (unbox req-id-box)
                           'stream stream-name
                           'text (bytes->string/utf-8 bstr #\uFFFD)
                           'truncated #f))]
            [else
             (define-values (safe _rest) (split-complete-utf8 (subbytes bstr 0 remaining)))
             (set-box! total-bytes-box MAX-OUTPUT-BYTES)
             (set-box! truncated?-box #t)
             (when (> (bytes-length safe) 0)
               (set-box! event-count-box (+ evs 1))
               (set! frame-to-send
                     (hasheq 'event "output"
                             'requestId (unbox req-id-box)
                             'stream stream-name
                             'text (bytes->string/utf-8 safe #\uFFFD)
                             'truncated #t)))])))
      (when frame-to-send
        (write-frame! protocol-out write-sema frame-to-send))))
  (make-output-port
   stream-name
   always-evt
   (lambda (bstr start end _non-block? _enable-break?)
     (define chunk (subbytes bstr start end))
     (when (> (bytes-length chunk) 0)
       (define combined (bytes-append pending chunk))
       (define-values (complete rest) (split-complete-utf8 combined))
       (set! pending rest)
       (emit-text! complete))
     (- end start))
   (lambda ()
     (when (> (bytes-length pending) 0)
       (emit-text! pending)
       (set! pending #"")))))

(define (non-empty-string? v)
  (and (string? v) (> (string-length v) 0)))

(define (run-test-protocol! [protocol-in (current-input-port)]
                            [protocol-out (current-output-port)])
  (with-handlers ([exn:mdl-protocol-frame-too-large? (lambda (_e) 1)])
    (run-test-protocol-inner! protocol-in protocol-out)))

(define (run-test-protocol-inner! protocol-in protocol-out)
  (define write-sema (make-semaphore 1))
  (define req-id-box (box #f))
  (define total-out-bytes (box 0))
  (define out-truncated? (box #f))

  (write-frame! protocol-out write-sema
                (hasheq 'event "ready" 'protocolVersion TEST-PROTOCOL-VERSION))

  (define frame (read-frame protocol-in))
  (cond
    [(eq? frame 'eof)
     (write-frame! protocol-out write-sema
                   (hasheq 'event "error"
                           'code "UNEXPECTED_EOF"
                           'message "Protocol input closed before receiving request"))
     1]
    [(eq? (car frame) 'fatal-error)
     (write-frame! protocol-out write-sema
                   (hasheq 'event "error"
                           'code (cadr frame)
                           'message (caddr frame)))
     1]
    [else
     (define req (cadr frame))
     (define req-id (hash-ref req 'requestId #f))
     (define op (hash-ref req 'op #f))
     (define root-dir (hash-ref req 'rootDir #f))
     (define entry-file (hash-ref req 'entryFile #f))
     (define mode (hash-ref req 'mode #f))
     (set-box! req-id-box (and (string? req-id) req-id))

     (cond
       [(not (and (non-empty-string? req-id)
                  (non-empty-string? op)
                  (non-empty-string? root-dir)
                  (non-empty-string? entry-file)
                  (or (not mode) (equal? mode "lang-mdl") (equal? mode "fload-loader"))))
        (write-frame! protocol-out write-sema
                      (hasheq 'event "error"
                              'requestId (if (string? req-id) req-id "")
                              'code "INVALID_REQUEST"
                              'message "Request requires non-empty requestId, op, rootDir, and entryFile"))
        1]
       [(and (equal? op "runTest") (not (non-empty-string? (hash-ref req 'testName #f))))
        (write-frame! protocol-out write-sema
                      (hasheq 'event "error"
                              'requestId req-id
                              'code "INVALID_REQUEST"
                              'message "runTest requires non-empty testName"))
        1]
       [(not (or (equal? op "listTests") (equal? op "runTest")))
        (write-frame! protocol-out write-sema
                      (hasheq 'event "error"
                              'requestId req-id
                              'code "UNSUPPORTED_OP"
                              'message (format "Unsupported test protocol op '~a'" op)))
        1]
       [else
        (define state-sema (make-semaphore 1))
        (define event-count-box (box 0))
        (define stdout-capture
          (make-bounded-output-port protocol-out write-sema "stdout" req-id-box
                                    total-out-bytes out-truncated? state-sema event-count-box))
        (define stderr-capture
          (make-bounded-output-port protocol-out write-sema "stderr" req-id-box
                                    total-out-bytes out-truncated? state-sema event-count-box))
        (define-values (session load-res)
          (parameterize ([current-output-port stdout-capture]
                         [current-error-port stderr-capture])
            (with-handlers ([exn:fail?
                             (lambda (e)
                               (values #f
                                       (hasheq 'status "load-error"
                                               'initDurationMs 0
                                               'source entry-file
                                               'message (exn-message e))))])
              (define s (make-mdl-test-session root-dir #:output-port stdout-capture))
              (values s (mdl-test-load-file! s entry-file mode)))))
        (define canon-source (hash-ref load-res 'source entry-file))
        (define init-ms (hash-ref load-res 'initDurationMs 0))
        (define err-line (hash-ref load-res 'line #f))
        (define err-col (hash-ref load-res 'column #f))
        (cond
          [(or (not session) (not (equal? (hash-ref load-res 'status) "ok")))
           (close-output-port stdout-capture)
           (close-output-port stderr-capture)
           (if (equal? op "listTests")
               (let* ([f0 (hasheq 'event "error"
                                  'requestId req-id
                                  'code "LOAD_ERROR"
                                  'status (hash-ref load-res 'status)
                                  'source canon-source
                                  'initDurationMs init-ms
                                  'message (hash-ref load-res 'message "Load failed")
                                  'outputTruncated (unbox out-truncated?))]
                      [f1 (if err-line (hash-set f0 'line err-line) f0)]
                      [f2 (if err-col (hash-set f1 'column err-col) f1)])
                 (write-frame! protocol-out write-sema f2))
               (let* ([src0 (hasheq 'file canon-source)]
                      [src1 (if err-line (hash-set src0 'line err-line) src0)]
                      [src2 (if err-col (hash-set src1 'column err-col) src1)])
                 (write-frame! protocol-out write-sema
                               (hasheq 'event "testResult"
                                       'requestId req-id
                                       'test (hasheq 'source canon-source
                                                     'name (hash-ref req 'testName)
                                                     'registrationIndex -1)
                                       'status (hash-ref load-res 'status)
                                       'durationMs 0
                                       'initDurationMs init-ms
                                       'source src2
                                       'message (hash-ref load-res 'message "Load failed")
                                       'outputTruncated (unbox out-truncated?)))))
           0]
          [(equal? op "listTests")
           (define tests
             (for/list ([t (in-list (mdl-test-session-tests session))])
               (hasheq 'source canon-source
                       'name (hash-ref t 'name)
                       'registrationIndex (hash-ref t 'registrationIndex))))
           (close-output-port stdout-capture)
           (close-output-port stderr-capture)
           (write-frame! protocol-out write-sema
                         (hasheq 'event "testInventory"
                                 'requestId req-id
                                 'source canon-source
                                 'initDurationMs init-ms
                                 'tests tests
                                 'outputTruncated (unbox out-truncated?)))
           0]
          [else
           (define target-name (hash-ref req 'testName))
           (define run-res
             (parameterize ([current-output-port stdout-capture]
                            [current-error-port stderr-capture])
               (mdl-test-run-selected!
                session target-name
                #:on-test-started
                (lambda (info)
                  (write-frame! protocol-out write-sema
                                (hasheq 'event "testStarted"
                                        'requestId req-id
                                        'test (hasheq 'source canon-source
                                                      'name (hash-ref info 'name)
                                                      'registrationIndex (hash-ref info 'registrationIndex))))))))
           (close-output-port stdout-capture)
           (close-output-port stderr-capture)
           (define base
             (hasheq 'event "testResult"
                     'requestId req-id
                     'test (hasheq 'source canon-source
                                   'name target-name
                                   'registrationIndex (hash-ref run-res 'registrationIndex -1))
                     'status (hash-ref run-res 'status)
                     'durationMs (hash-ref run-res 'durationMs 0)
                     'initDurationMs init-ms
                     'source (hasheq 'file canon-source)
                     'outputTruncated (unbox out-truncated?)))
           (define with-msg
             (if (hash-has-key? run-res 'message)
                 (hash-set base 'message (hash-ref run-res 'message))
                 base))
           (define with-exp
             (if (hash-has-key? run-res 'expected)
                 (hash-set (hash-set with-msg 'expected (hash-ref run-res 'expected))
                           'expectedTruncated (hash-ref run-res 'expectedTruncated #f))
                 with-msg))
           (define final-res
             (if (hash-has-key? run-res 'actual)
                 (hash-set (hash-set with-exp 'actual (hash-ref run-res 'actual))
                           'actualTruncated (hash-ref run-res 'actualTruncated #f))
                 with-exp))
           (write-frame! protocol-out write-sema final-res)
           0])])]))

(module+ main
  (exit (run-test-protocol!)))
