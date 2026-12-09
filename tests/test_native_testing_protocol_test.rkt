#lang racket/base
;; Framed stdio protocol, spoofing, bounding, EOF, and fresh-process isolation tests for M7.1.
(require json racket/file racket/path racket/port racket/runtime-path racket/string rackunit
         "../mdl/capabilities.rkt"
         "../mdl/test-protocol.rkt")

(define-runtime-path repo-root "..")

(define (encode-frame obj)
  (define payload (jsexpr->bytes obj))
  (bytes-append
   (string->bytes/utf-8 (format "Content-Length: ~a\r\n\r\n" (bytes-length payload)))
   payload))

(define (read-all-frames in)
  (let loop ([acc '()])
    (define line-bytes (read-bytes-line in 'any))
    (cond
      [(eof-object? line-bytes) (reverse acc)]
      [(zero? (bytes-length line-bytes)) (loop acc)]
      [else
       (define hdr (bytes->string/utf-8 line-bytes))
       (define m (regexp-match #px"^Content-Length:\\s*([0-9]+)\\s*$" hdr))
       (unless m (error 'read-all-frames "Bad frame header: ~a" hdr))
       (define len (string->number (cadr m)))
       (read-bytes-line in 'any) ; blank line
       (define body (read-bytes len in))
       (loop (cons (bytes->jsexpr body) acc))])))

(define (run-protocol-in-process req-bytes)
  (define in (open-input-bytes req-bytes))
  (define out (open-output-bytes))
  (define code (run-test-protocol! in out))
  (values code (read-all-frames (open-input-bytes (get-output-bytes out)))))

(test-case "1. capabilities advertise testSupported and testProtocolVersions"
  (define caps (mdl-runtime-capabilities))
  (check-true (hash-ref caps 'testSupported))
  (check-equal? (hash-ref caps 'testProtocolVersions) '("1.0"))
  (check-true (hash-ref caps 'persistentSession))
  (check-true (hash-ref caps 'debugSupported)))

(test-case "2. Protocol rejects malformed, duplicate Content-Length, oversized, and EOF frames"
  (define-values (c1 f1) (run-protocol-in-process #""))
  (check-equal? c1 1)
  (check-equal? (hash-ref (cadr f1) 'code) "UNEXPECTED_EOF")

  (define-values (c2 f2) (run-protocol-in-process #"Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}"))
  (check-equal? c2 1)
  (check-equal? (hash-ref (cadr f2) 'code) "INVALID_FRAME")

  (define-values (c3 f3) (run-protocol-in-process #"Content-Length: 99999999\r\n\r\n{}"))
  (check-equal? c3 1)
  (check-equal? (hash-ref (cadr f3) 'code) "FRAME_TOO_LARGE")

  (define-values (c4 f4) (run-protocol-in-process #"Content-Length: 10\r\n\r\n{"))
  (check-equal? c4 1)
  (check-equal? (hash-ref (cadr f4) 'code) "UNEXPECTED_EOF"))

(test-case "3. Output spoofing attempt is contained in output event; Unicode and bounding work"
  (define tmp (make-temporary-file "mdl-m71-proto-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define f (build-path tmp "spoof.mdl"))
      (call-with-output-file f #:exists 'replace
        (lambda (out)
          (write-string
           (string-append
            "#lang mdl\n"
            "<DEFINE T-SPOOF ()\n"
            "  <PRINC \"Content-Length: 999\\r\\n\\r\\n{\\\"event\\\":\\\"testResult\\\",\\\"status\\\":\\\"passed\\\"}\\n\">\n"
            "  <PRINC \"spoofed-ok\\n\">\n"
            "  <TEST-ASSERT-EQ 1 1>>\n"
            "<TEST-REGISTER \"spoof\" ,T-SPOOF>\n")
           out)))
      (define req
        (encode-frame (hasheq 'requestId "r-spoof"
                              'op "runTest"
                              'rootDir (path->string tmp)
                              'entryFile (path->string f)
                              'testName "spoof")))
      (define-values (code frames) (run-protocol-in-process req))
      (check-equal? code 0)
      (define events (map (lambda (fr) (hash-ref fr 'event)) frames))
      (check-not-false (member "ready" events) "ready event")
      (check-not-false (member "testStarted" events) "testStarted event")
      (define results (filter (lambda (fr) (equal? (hash-ref fr 'event) "testResult")) frames))
      (check-equal? (length results) 1)
      (check-equal? (hash-ref (car results) 'status) "passed")
      (define out-text
        (apply string-append
               (for/list ([fr (in-list frames)] #:when (equal? (hash-ref fr 'event) "output"))
                 (hash-ref fr 'text))))
      (check-true (string-contains? out-text "spoofed-ok"))
      (check-true (string-contains? out-text "Content-Length: 999"))
      ;; Direct fragmented multi-byte UTF-8 test on make-bounded-output-port
      (define u-out (open-output-bytes))
      (define u-sema (make-semaphore 1))
      (define u-total (box 0))
      (define u-trunc (box #f))
      (define u-port (make-bounded-output-port u-out u-sema "stdout" (box "r-utf8") u-total u-trunc))
      (define utf8-bs (string->bytes/utf-8 "café λ 🎉"))
      (for ([b (in-bytes utf8-bs)])
        (write-bytes (bytes b) u-port))
      (close-output-port u-port)
      (define u-frames (read-all-frames (open-input-bytes (get-output-bytes u-out))))
      (define u-text (apply string-append (map (lambda (fr) (hash-ref fr 'text)) u-frames)))
      (check-equal? u-text "café λ 🎉")
      (check-false (unbox u-trunc)))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "4. Fresh-process isolation & hanging test-body termination via testStarted"
  (define tmp (make-temporary-file "mdl-m71-proc-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define f (build-path tmp "iso.mdl"))
      (call-with-output-file f #:exists 'replace
        (lambda (out)
          (write-string
           (string-append
            "#lang mdl\n"
            "<DEFINE T-SET () <SETG LEAK 99> <TEST-ASSERT <GASSIGNED? LEAK>>>\n"
            "<DEFINE T-CHK () <TEST-ASSERT <NOT <GASSIGNED? LEAK>>>>\n"
            "<DEFINE T-HANG () <REPEAT () <+ 1 1>>>\n"
            "<TEST-REGISTER \"set\" ,T-SET>\n"
            "<TEST-REGISTER \"chk\" ,T-CHK>\n"
            "<TEST-REGISTER \"hang\" ,T-HANG>\n")
           out)))
      (define (spawn-one test-name)
        (define-values (proc stdout-in stdin-out stderr-in)
          (subprocess #f #f #f (find-executable-path "racket")
                      "-S" (path->string repo-root) "-l" "mdl/test-protocol"))
        (write-bytes
         (encode-frame (hasheq 'requestId "iso"
                               'op "runTest"
                               'rootDir (path->string tmp)
                               'entryFile (path->string f)
                               'testName test-name))
         stdin-out)
        (close-output-port stdin-out)
        (define frames (read-all-frames stdout-in))
        (close-input-port stdout-in)
        (close-input-port stderr-in)
        (subprocess-wait proc)
        frames)

      (define f-set (spawn-one "set"))
      (check-equal? (hash-ref (car (filter (lambda (fr) (equal? (hash-ref fr 'event) "testResult")) f-set)) 'status) "passed")
      (define f-chk (spawn-one "chk"))
      (check-equal? (hash-ref (car (filter (lambda (fr) (equal? (hash-ref fr 'event) "testResult")) f-chk)) 'status) "passed")

      ;; Hanging test: wait for testStarted, then kill and confirm exit
      (define-values (h-proc h-out h-in h-err)
        (subprocess #f #f #f (find-executable-path "racket")
                    "-S" (path->string repo-root) "-l" "mdl/test-protocol"))
      (write-bytes
       (encode-frame (hasheq 'requestId "hang-1"
                             'op "runTest"
                             'rootDir (path->string tmp)
                             'entryFile (path->string f)
                             'testName "hang"))
       h-in)
      (close-output-port h-in)
      ;; Read frames until testStarted arrives
      (define saw-started?
        (let loop ()
          (define l (read-bytes-line h-out 'any))
          (cond
            [(eof-object? l) #f]
            [(regexp-match #px"^Content-Length:\\s*([0-9]+)\\s*$" (bytes->string/utf-8 l))
             => (lambda (m)
                  (read-bytes-line h-out 'any)
                  (define obj (bytes->jsexpr (read-bytes (string->number (cadr m)) h-out)))
                  (if (equal? (hash-ref obj 'event #f) "testStarted")
                      #t
                      (loop)))]
            [else (loop)])))
      (check-true saw-started?)
      (subprocess-kill h-proc #t)
      (subprocess-wait h-proc)
      (check-false (eq? (subprocess-status h-proc) 'running))
      (close-input-port h-out)
      (close-input-port h-err))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "5. Bounded output truncation caps emitted bytes at MAX-OUTPUT-BYTES"
  (define u-out (open-output-bytes))
  (define u-sema (make-semaphore 1))
  (define u-total (box 0))
  (define u-trunc (box #f))
  (define u-port (make-bounded-output-port u-out u-sema "stdout" (box "r-trunc") u-total u-trunc))
  (define big (make-bytes (+ MAX-OUTPUT-BYTES 1024) (char->integer #\A)))
  (write-bytes big u-port)
  (close-output-port u-port)
  (check-true (unbox u-trunc))
  (check-equal? (unbox u-total) MAX-OUTPUT-BYTES)
  (define frames (read-all-frames (open-input-bytes (get-output-bytes u-out))))
  (check-true (ormap (lambda (fr) (equal? (hash-ref fr 'truncated #f) #t)) frames)))

(test-case "6. Hanging initialization emits ready but never testStarted"
  (define tmp (make-temporary-file "mdl-m71-inithang-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define f (build-path tmp "inithang.mdl"))
      (call-with-output-file f #:exists 'replace
        (lambda (out)
          (write-string
           (string-append
            "#lang mdl\n"
            "<REPEAT () <+ 1 1>>\n"
            "<DEFINE T-NEVER () <TEST-ASSERT-EQ 1 1>>\n"
            "<TEST-REGISTER \"never\" ,T-NEVER>\n")
           out)))
      (define-values (proc p-out p-in p-err)
        (subprocess #f #f #f (find-executable-path "racket")
                    "-S" (path->string repo-root) "-l" "mdl/test-protocol"))
      (write-bytes
       (encode-frame (hasheq 'requestId "init-hang"
                             'op "runTest"
                             'rootDir (path->string tmp)
                             'entryFile (path->string f)
                             'testName "never"))
       p-in)
      (close-output-port p-in)
      ;; Read ready frame, then wait briefly to verify testStarted never arrives
      (define ready-line (read-bytes-line p-out 'any))
      (check-not-false (regexp-match? #px"^Content-Length:" (bytes->string/utf-8 ready-line)))
      (read-bytes-line p-out 'any)
      (define ready-m (regexp-match #px"^Content-Length:\\s*([0-9]+)\\s*$" (bytes->string/utf-8 ready-line)))
      (define ready-obj (bytes->jsexpr (read-bytes (string->number (cadr ready-m)) p-out)))
      (check-equal? (hash-ref ready-obj 'event) "ready")
      (check-false (sync/timeout 0.4 p-out))
      (subprocess-kill proc #t)
      (subprocess-wait proc)
      (close-input-port p-out)
      (close-input-port p-err))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "7. Missing or non-directory rootDir returns structured LOAD_ERROR / load-error"
  (define missing-dir "/tmp/mdl-m71-definitely-does-not-exist-999999")
  (define req-list
    (encode-frame (hasheq 'requestId "miss-list"
                          'op "listTests"
                          'rootDir missing-dir
                          'entryFile (string-append missing-dir "/a.mdl"))))
  (define-values (c1 f1) (run-protocol-in-process req-list))
  (check-equal? c1 0)
  (define err-frame (cadr f1))
  (check-equal? (hash-ref err-frame 'event) "error")
  (check-equal? (hash-ref err-frame 'code) "LOAD_ERROR")

  (define req-run
    (encode-frame (hasheq 'requestId "miss-run"
                          'op "runTest"
                          'rootDir missing-dir
                          'entryFile (string-append missing-dir "/a.mdl")
                          'testName "t1")))
  (define-values (c2 f2) (run-protocol-in-process req-run))
  (check-equal? c2 0)
  (define res-frame (cadr f2))
  (check-equal? (hash-ref res-frame 'event) "testResult")
  (check-equal? (hash-ref res-frame 'status) "load-error"))

(test-case "8. Incremental header bound, incomplete header EOF, invalid UTF-8, and output event cap (F-02)"
  ;; Unterminated oversized header
  (define big-hdr (make-bytes (+ MAX-HEADER-BYTES 64) (char->integer #\X)))
  (define-values (c1 f1) (run-protocol-in-process big-hdr))
  (check-equal? c1 1)
  (check-equal? (hash-ref (cadr f1) 'code) "HEADER_TOO_LARGE")

  ;; Incomplete header at EOF
  (define-values (c2 f2) (run-protocol-in-process #"Content-Length: 5\r\n"))
  (check-equal? c2 1)
  (check-equal? (hash-ref (cadr f2) 'code) "UNEXPECTED_EOF")

  ;; Invalid UTF-8 payload
  (define bad-utf8 #"\xFF\xFE\xFD")
  (define bad-frame
    (bytes-append (string->bytes/utf-8 (format "Content-Length: ~a\r\n\r\n" (bytes-length bad-utf8)))
                  bad-utf8))
  (define-values (c3 f3) (run-protocol-in-process bad-frame))
  (check-equal? c3 1)
  (check-equal? (hash-ref (cadr f3) 'code) "INVALID_FRAME")

  ;; Output event count cap
  (define u-out (open-output-bytes))
  (define u-sema (make-semaphore 1))
  (define u-total (box 0))
  (define u-trunc (box #f))
  (define u-ev (box 0))
  (define u-port (make-bounded-output-port u-out u-sema "stdout" (box "r-ev")
                                          u-total u-trunc (make-semaphore 1) u-ev))
  (for ([_i (in-range (+ MAX-OUTPUT-EVENTS 50))])
    (write-bytes #"a" u-port)
    (flush-output u-port))
  (close-output-port u-port)
  (check-true (unbox u-trunc))
  (check-equal? (unbox u-ev) MAX-OUTPUT-EVENTS))

(test-case "9. Init QUIT emits no testStarted; CRLF reader error forwards exact line/column (F-01, F-04)"
  (define tmp (make-temporary-file "mdl-m71-proto-init-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (for ([mode (in-list '("fload-loader" "lang-mdl"))])
        (define f (build-path tmp (string-append "q_" mode ".mdl")))
        (call-with-output-file f #:exists 'replace
          (lambda (out)
            (write-string
             (string-append
              (if (equal? mode "lang-mdl") "#lang mdl\n" "")
              "<DEFINE T-Q () <TEST-ASSERT T>>\n"
              "<TEST-REGISTER \"q\" ,T-Q>\n"
              "<QUIT>\n")
             out)))
        (define req
          (encode-frame (hasheq 'requestId (string-append "req-" mode)
                                'op "runTest"
                                'mode mode
                                'rootDir (path->string tmp)
                                'entryFile (path->string f)
                                'testName "q")))
        (define-values (c frs) (run-protocol-in-process req))
        (check-equal? c 0)
        (check-false (ormap (lambda (fr) (equal? (hash-ref fr 'event) "testStarted")) frs))
        (define tr (car (filter (lambda (fr) (equal? (hash-ref fr 'event) "testResult")) frs)))
        (check-equal? (hash-ref tr 'status) "quit"))

      ;; CRLF reader error forwards exact line and column
      (define err-f (build-path tmp "crlf_err.mdl"))
      (call-with-output-file err-f #:exists 'replace
        (lambda (out)
          (write-string "#lang mdl\r\n\r\n   )\r\n" out)))
      (define req-err
        (encode-frame (hasheq 'requestId "req-crlf"
                              'op "listTests"
                              'rootDir (path->string tmp)
                              'entryFile (path->string err-f))))
      (define-values (ce fre) (run-protocol-in-process req-err))
      (check-equal? ce 0)
      (define ef (cadr fre))
      (check-equal? (hash-ref ef 'code) "LOAD_ERROR")
      (check-equal? (hash-ref ef 'line) 3)
      (check-equal? (hash-ref ef 'column) 4))
    (lambda () (delete-directory/files tmp #:must-exist? #f))))
