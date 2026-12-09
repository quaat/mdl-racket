#lang racket/base
(require rackunit
         json
         racket/file
         racket/port
         "../mdl/capabilities.rkt"
         "../mdl/listener-protocol.rkt")

(define (with-temp-dir proc)
  (define dir (make-temporary-directory "mdl-proto-test-~a"))
  (dynamic-wind
    void
    (lambda () (proc dir))
    (lambda () (delete-directory/files dir #:must-exist? #f))))

(define (send-frame! out obj)
  (define payload (jsexpr->bytes obj))
  (define header (string->bytes/utf-8 (format "Content-Length: ~a\r\n\r\n" (bytes-length payload))))
  (write-bytes header out)
  (write-bytes payload out)
  (flush-output out))

(define (recv-frame! in)
  (let loop ([len #f])
    (define line-bytes (read-bytes-line in 'any))
    (cond
      [(eof-object? line-bytes) 'eof]
      [(zero? (bytes-length line-bytes))
       (unless len (error 'recv-frame! "missing Content-Length"))
       (bytes->jsexpr (read-bytes len in))]
      [else
       (define line (bytes->string/utf-8 line-bytes))
       (define m (regexp-match #px"^Content-Length:\\s*([0-9]+)\\s*$" line))
       (loop (if m (string->number (cadr m)) len))])))

(define (recv-until-response! in target-id)
  (let loop ([events '()])
    (define msg (recv-frame! in))
    (cond
      [(eq? msg 'eof) (error 'recv-until-response! "unexpected EOF waiting for ~a" target-id)]
      [(equal? (hash-ref msg 'id #f) target-id)
       (values msg (reverse events))]
      [else
       (loop (cons msg events))])))

(test-case "mdl-runtime-capabilities reports protocolVersions 1.0 and persistentSession"
  (define caps (mdl-runtime-capabilities))
  (check-equal? (hash-ref caps 'protocolVersions) '("1.0"))
  (check-true (hash-ref caps 'persistentSession))
  (check-true (hash-ref caps 'interruptSupported)))

(test-case "listener protocol initialize, eval, stream output, interrupt, load, inputResponse, shutdown"
  (with-temp-dir
    (lambda (dir)
      (call-with-output-file (build-path dir "sample.mud")
        (lambda (p) (display "<SETG FROM-LOAD 55>\n" p)))
      (call-with-output-file (build-path dir "mod.mdl")
        (lambda (p) (display "#lang mdl\n<+ 1 1>\n" p)))

      (define-values (c2s-in c2s-out) (make-pipe))
      (define-values (s2c-in s2c-out) (make-pipe))
      (define srv
        (thread (lambda () (run-listener-protocol! dir c2s-in s2c-out))))

      ;; Invalid protocol version
      (send-frame! c2s-out (hasheq 'id "1" 'op "initialize" 'protocolVersion "9.9"))
      (define-values (r1 _) (recv-until-response! s2c-in "1"))
      (check-false (hash-ref r1 'ok))
      (check-equal? (hash-ref (hash-ref r1 'error) 'code) "UNSUPPORTED_PROTOCOL")

      ;; Valid initialize
      (send-frame! c2s-out (hasheq 'id "2" 'op "initialize" 'protocolVersion "1.0"))
      (define-values (r2 _e2) (recv-until-response! s2c-in "2"))
      (check-true (hash-ref r2 'ok))
      (check-equal? (hash-ref (hash-ref r2 'result) 'protocolVersion) "1.0")
      (define ready-ev (recv-frame! s2c-in))
      (check-equal? (hash-ref ready-ev 'event) "state")
      (check-equal? (hash-ref ready-ev 'state) "ready")

      ;; Capabilities
      (send-frame! c2s-out (hasheq 'id "3" 'op "capabilities"))
      (define-values (r3 _e3) (recv-until-response! s2c-in "3"))
      (check-true (hash-ref r3 'ok))
      (check-equal? (hash-ref (hash-ref r3 'result) 'protocolVersions) '("1.0"))

      ;; Evaluate with streamed output and state
      (send-frame! c2s-out (hasheq 'id "4" 'op "evaluate" 'source "<PRINC \"hello\"> <SETG V 10>"))
      (define-values (r4 ev4) (recv-until-response! s2c-in "4"))
      (check-true (hash-ref r4 'ok))
      (check-equal? (hash-ref (hash-ref r4 'result) 'status) "ok")
      (check-true (pair? (filter (lambda (e)
                                   (and (equal? (hash-ref e 'event #f) "output")
                                        (equal? (hash-ref e 'text #f) "hello")))
                                 ev4)))
      ;; Wait for ready event after evaluation
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "ready"))
          (loop)))

      ;; Interrupt infinite loop
      (send-frame! c2s-out (hasheq 'id "5" 'op "evaluate" 'source "<REPEAT () <+ 1 1>>"))
      ;; Wait briefly for evaluating state
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "evaluating"))
          (loop)))
      (send-frame! c2s-out (hasheq 'id "6" 'op "interrupt"))
      ;; "5" and "6" responses may arrive in either order
      (define responses (make-hash))
      (let loop ()
        (unless (and (hash-has-key? responses "5")
                     (hash-has-key? responses "6"))
          (define msg (recv-frame! s2c-in))
          (when (eq? msg 'eof) (error 'test "unexpected EOF waiting for 5 and 6"))
          (define msg-id (hash-ref msg 'id #f))
          (when msg-id (hash-set! responses msg-id msg))
          (loop)))
      (define r6 (hash-ref responses "6"))
      (define r5 (hash-ref responses "5"))
      (check-true (hash-ref r6 'ok))
      (check-true (hash-ref (hash-ref r6 'result) 'interrupted))
      (check-true (hash-ref r5 'ok))
      (check-equal? (hash-ref (hash-ref r5 'result) 'status) "interrupted")
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "ready"))
          (loop)))

      ;; Session stays healthy after interrupt
      (send-frame! c2s-out (hasheq 'id "7" 'op "evaluate" 'source "<+ ,V 5>"))
      (define-values (r7 _e7) (recv-until-response! s2c-in "7"))
      (check-true (hash-ref r7 'ok))
      (check-equal? (hash-ref (car (hash-ref (hash-ref r7 'result) 'results)) 'value) "15")
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "ready"))
          (loop)))

      ;; Load valid .mud and reject #lang mdl
      (send-frame! c2s-out (hasheq 'id "8" 'op "load" 'path "sample.mud"))
      (define-values (r8 _e8) (recv-until-response! s2c-in "8"))
      (check-equal? (hash-ref (hash-ref r8 'result) 'status) "ok")
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "ready"))
          (loop)))

      (send-frame! c2s-out (hasheq 'id "9" 'op "load" 'path "mod.mdl"))
      (define-values (r9 _e9) (recv-until-response! s2c-in "9"))
      (check-equal? (hash-ref (hash-ref r9 'result) 'status) "unsupported")
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "ready"))
          (loop)))

      ;; Idle inputResponse rejected
      (send-frame! c2s-out (hasheq 'id "10" 'op "inputResponse" 'data "abc\n" 'eof #f))
      (define-values (r10 _e10) (recv-until-response! s2c-in "10"))
      (check-false (hash-ref r10 'ok))
      (check-equal? (hash-ref (hash-ref r10 'error) 'code) "NOT_WAITING_FOR_INPUT")

      ;; sourceDescriptor offsets error coordinates
      (send-frame! c2s-out (hasheq 'id "10a" 'op "evaluate" 'source "<+ 1"
                                   'sourceDescriptor (hasheq 'sourceName "sel.mud" 'startLine 10 'startColumn 5)))
      (define-values (r10a _e10a) (recv-until-response! s2c-in "10a"))
      (check-equal? (hash-ref (hash-ref (hash-ref r10a 'result) 'error) 'line) 10)
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "ready"))
          (loop)))

      ;; Request-correlated input with READSTRING, stale requestId rejection, and non-leaking EOF
      (send-frame! c2s-out (hasheq 'id "10c" 'op "evaluate" 'source "<READSTRING <ISTRING 2> ,INCHAN>"))
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (equal? (hash-ref ev 'event #f) "waitingForInput")
          (loop)))
      (send-frame! c2s-out (hasheq 'id "10d" 'op "inputResponse" 'requestId "wrong-id" 'data "x\n"))
      (define-values (r10d _e10d) (recv-until-response! s2c-in "10d"))
      (check-false (hash-ref r10d 'ok))
      (check-equal? (hash-ref (hash-ref r10d 'error) 'code) "STALE_REQUEST_ID")

      (send-frame! c2s-out (hasheq 'id "10e" 'op "inputResponse" 'requestId "10c" 'data "hi" 'eof #t))
      (define-values (r10e _e10e) (recv-until-response! s2c-in "10e"))
      (check-true (hash-ref r10e 'ok))
      (define-values (r10c _e10c) (recv-until-response! s2c-in "10c"))
      (check-equal? (hash-ref (hash-ref r10c 'result) 'status) "ok")
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "ready"))
          (loop)))

      ;; EOF from 10c does NOT leak into 10f
      (send-frame! c2s-out (hasheq 'id "10f" 'op "evaluate" 'source "<READSTRING <ISTRING 2> ,INCHAN>"))
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (equal? (hash-ref ev 'event #f) "waitingForInput")
          (loop)))
      (send-frame! c2s-out (hasheq 'id "10g" 'op "inputResponse" 'requestId "10f" 'data "ok"))
      (define-values (r10g _e10g) (recv-until-response! s2c-in "10g"))
      (check-true (hash-ref r10g 'ok))
      (define-values (r10f _e10f) (recv-until-response! s2c-in "10f"))
      (check-equal? (hash-ref (hash-ref r10f 'result) 'status) "ok")
      (let loop ()
        (define ev (recv-frame! s2c-in))
        (unless (and (equal? (hash-ref ev 'event #f) "state")
                     (equal? (hash-ref ev 'state #f) "ready"))
          (loop)))

      ;; Invalid params
      (send-frame! c2s-out (hasheq 'id "10b" 'op "evaluate" 'source 123))
      (define-values (r10b _e10b) (recv-until-response! s2c-in "10b"))
      (check-false (hash-ref r10b 'ok))
      (check-equal? (hash-ref (hash-ref r10b 'error) 'code) "INVALID_PARAMS")

      ;; Malformed frame header
      (write-bytes #"Bad-Header: xyz\r\n\r\n" c2s-out)
      (flush-output c2s-out)
      (define err-frame (recv-frame! s2c-in))
      (check-false (hash-ref err-frame 'ok))
      (check-equal? (hash-ref (hash-ref err-frame 'error) 'code) "INVALID_FRAME")

      ;; Shutdown
      (send-frame! c2s-out (hasheq 'id "11" 'op "shutdown"))
      (define-values (r11 _e11) (recv-until-response! s2c-in "11"))
      (check-true (hash-ref r11 'ok))
      (check-true (hash-ref (hash-ref r11 'result) 'stopped))

      (close-output-port c2s-out)
      (sync srv))))

(test-case "listener protocol rejects oversized header cleanly"
  (with-temp-dir
    (lambda (dir)
      (define-values (c2s-in c2s-out) (make-pipe))
      (define-values (s2c-in s2c-out) (make-pipe))
      (define srv (thread (lambda () (run-listener-protocol! dir c2s-in s2c-out))))
      (write-bytes (make-bytes 17000 (char->integer #\A)) c2s-out)
      (write-bytes #"\r\n\r\n" c2s-out)
      (flush-output c2s-out)
      (define err (recv-frame! s2c-in))
      (check-false (hash-ref err 'ok))
      (check-equal? (hash-ref (hash-ref err 'error) 'code) "HEADER_TOO_LARGE")
      (close-output-port c2s-out)
      (sync srv))))

(test-case "listener protocol survives 25 consecutive break-thread interrupts without hash deadlock"
  (with-temp-dir
    (lambda (dir)
      (define-values (c2s-in c2s-out) (make-pipe))
      (define-values (s2c-in s2c-out) (make-pipe))
      (define srv (thread (lambda () (run-listener-protocol! dir c2s-in s2c-out))))
      (send-frame! c2s-out (hasheq 'id "init" 'op "initialize" 'protocolVersion "1.0"))
      (define-values (r-init _) (recv-until-response! s2c-in "init"))
      (check-true (hash-ref r-init 'ok))
      (recv-frame! s2c-in) ; ready
      (for ([i (in-range 1 26)])
        (define ev-id (format "loop-~a" i))
        (define int-id (format "int-~a" i))
        (define ok-id (format "ok-~a" i))
        (send-frame! c2s-out (hasheq 'id ev-id 'op "evaluate" 'source "<REPEAT () <+ 1 1>>"))
        (let loop ()
          (define ev (recv-frame! s2c-in))
          (unless (and (equal? (hash-ref ev 'event #f) "state")
                       (equal? (hash-ref ev 'state #f) "evaluating"))
            (loop)))
        (send-frame! c2s-out (hasheq 'id int-id 'op "interrupt"))
        (define responses (make-hash))
        (let loop ()
          (unless (and (hash-has-key? responses ev-id)
                       (hash-has-key? responses int-id))
            (define msg (recv-frame! s2c-in))
            (when (eq? msg 'eof) (error 'test "unexpected EOF"))
            (define msg-id (hash-ref msg 'id #f))
            (when msg-id (hash-set! responses msg-id msg))
            (loop)))
        (check-equal? (hash-ref (hash-ref (hash-ref responses ev-id) 'result) 'status) "interrupted")
        (send-frame! c2s-out (hasheq 'id ok-id 'op "evaluate" 'source "<+ 2 3>"))
        (define-values (r-ok _e) (recv-until-response! s2c-in ok-id))
        (check-true (hash-ref r-ok 'ok))
        (check-equal? (hash-ref (car (hash-ref (hash-ref r-ok 'result) 'results)) 'value) "5"))
      (send-frame! c2s-out (hasheq 'id "bye" 'op "shutdown"))
      (recv-until-response! s2c-in "bye")
      (close-output-port c2s-out)
      (sync srv))))
