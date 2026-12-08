#lang racket/base
(require rackunit
         json
         racket/file
         racket/port
         "../mdl/capabilities.rkt"
         "../mdl/debug-protocol.rkt")

(define (with-temp-dir proc)
  (define dir (make-temporary-directory "mdl-dbg-proto-~a"))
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

(define (wait-for-event! in event-name)
  (let loop ()
    (define msg (recv-frame! in))
    (cond
      [(eq? msg 'eof) (error 'wait-for-event! "unexpected EOF waiting for ~a" event-name)]
      [(equal? (hash-ref msg 'event #f) event-name) msg]
      [else (loop)])))

(test-case "debug capabilities advertised"
  (define caps (mdl-runtime-capabilities))
  (check-true (hash-ref caps 'debugSupported))
  (check-equal? (hash-ref caps 'debugProtocolVersions) '("1.0")))

(test-case "debug protocol: #lang mdl breakpoints, recursion stack, inspection, stale refs, stepping"
  (with-temp-dir
    (lambda (dir)
      (define prog-path (path->string (build-path dir "rec.mdl")))
      (call-with-output-file prog-path
        (lambda (p)
          (display "#lang mdl\n" p)                       ; line 1
          (display "<SETG G-VAL '(10 20)>\n" p)           ; line 2
          (display "<DEFINE SUM (N)\n" p)                ; line 3
          (display "  <COND (<L=? .N 0> 0)\n" p)          ; line 4
          (display "        (T <+ .N <SUM <- .N 1>>>)>>\n" p) ; line 5
          (display "<PRIN1 <SUM 2>>\n" p)                 ; line 6
          (display "<CRLF>\n" p)))                        ; line 7

      (define-values (c2s-in c2s-out) (make-pipe))
      (define-values (s2c-in s2c-out) (make-pipe))
      (define srv (thread (lambda () (run-debug-protocol! c2s-in s2c-out))))

      (send-frame! c2s-out (hasheq 'id "1" 'op "initialize" 'protocolVersion "1.0"))
      (define-values (r1 _) (recv-until-response! s2c-in "1"))
      (check-true (hash-ref r1 'ok))
      (check-equal? (hash-ref (wait-for-event! s2c-in "initialized") 'event) "initialized")

      (send-frame! c2s-out (hasheq 'id "2" 'op "launch" 'mode "lang-mdl"
                                   'rootDir (path->string dir) 'entryFile prog-path))
      (define-values (r2 _2) (recv-until-response! s2c-in "2"))
      (check-true (hash-ref r2 'ok))

      ;; Set breakpoint at line 4 (recursive SUM body)
      (send-frame! c2s-out (hasheq 'id "3" 'op "setBreakpoints" 'source prog-path 'lines '(4)))
      (define-values (r3 _3) (recv-until-response! s2c-in "3"))
      (check-true (hash-ref r3 'ok))

      (send-frame! c2s-out (hasheq 'id "4" 'op "configurationDone"))
      (define-values (r4 _4) (recv-until-response! s2c-in "4"))
      (check-true (hash-ref r4 'ok))

      ;; Wait for breakpoint stop
      (define stop1 (wait-for-event! s2c-in "stopped"))
      (check-equal? (hash-ref stop1 'reason) "breakpoint")

      ;; Stack trace & scopes & variables
      (send-frame! c2s-out (hasheq 'id "5" 'op "stackTrace"))
      (define-values (r5 _5) (recv-until-response! s2c-in "5"))
      (define frames (hash-ref (hash-ref r5 'result) 'frames))
      (check-true (>= (length frames) 2))
      (define top-frame-id (hash-ref (car frames) 'id))

      (send-frame! c2s-out (hasheq 'id "6" 'op "scopes" 'frameId top-frame-id))
      (define-values (r6 _6) (recv-until-response! s2c-in "6"))
      (define scopes (hash-ref (hash-ref r6 'result) 'scopes))
      (check-equal? (map (lambda (s) (hash-ref s 'name)) scopes) '("Locals" "Globals" "OBLISTs"))
      (define locals-ref (hash-ref (car scopes) 'variablesReference))
      (define globals-ref (hash-ref (cadr scopes) 'variablesReference))

      (send-frame! c2s-out (hasheq 'id "7" 'op "variables" 'variablesReference locals-ref))
      (define-values (r7 _7) (recv-until-response! s2c-in "7"))
      (define local-vars (hash-ref (hash-ref r7 'result) 'variables))
      (check-true (pair? (filter (lambda (v) (equal? (hash-ref v 'name) "N")) local-vars)))

      ;; Expand global LIST G-VAL
      (send-frame! c2s-out (hasheq 'id "8" 'op "variables" 'variablesReference globals-ref))
      (define-values (r8 _8) (recv-until-response! s2c-in "8"))
      (define g-vars (hash-ref (hash-ref r8 'result) 'variables))
      (define gval-entry (car (filter (lambda (v) (equal? (hash-ref v 'name) "G-VAL")) g-vars)))
      (define gval-ref (hash-ref gval-entry 'variablesReference))
      (check-true (> gval-ref 0))
      (send-frame! c2s-out (hasheq 'id "9" 'op "variables" 'variablesReference gval-ref))
      (define-values (r9 _9) (recv-until-response! s2c-in "9"))
      (check-equal? (length (hash-ref (hash-ref r9 'result) 'variables)) 2)

      ;; stepIn
      (send-frame! c2s-out (hasheq 'id "10" 'op "stepIn"))
      (define-values (r10 _10) (recv-until-response! s2c-in "10"))
      (check-true (hash-ref r10 'ok))
      (define stop2 (wait-for-event! s2c-in "stopped"))
      (check-equal? (hash-ref stop2 'reason) "step")

      ;; Stale reference from previous generation must fail
      (send-frame! c2s-out (hasheq 'id "11" 'op "variables" 'variablesReference locals-ref))
      (define-values (r11 _11) (recv-until-response! s2c-in "11"))
      (check-false (hash-ref r11 'ok))
      (check-equal? (hash-ref (hash-ref r11 'error) 'code) "STALE_REFERENCE")

      ;; Clear breakpoints and continue to completion
      (send-frame! c2s-out (hasheq 'id "12" 'op "setBreakpoints" 'source prog-path 'lines '()))
      (define-values (r12 _12) (recv-until-response! s2c-in "12"))
      (check-true (hash-ref r12 'ok))

      (send-frame! c2s-out (hasheq 'id "13" 'op "continue"))
      (define-values (r13 _13) (recv-until-response! s2c-in "13"))
      (check-true (hash-ref r13 'ok))
      (define exited (wait-for-event! s2c-in "exited"))
      (check-equal? (hash-ref exited 'exitCode) 0)

      (send-frame! c2s-out (hasheq 'id "14" 'op "terminate"))
      (define-values (r14 _14) (recv-until-response! s2c-in "14"))
      (check-true (hash-ref r14 'ok))

      (close-output-port c2s-out)
      (sync srv))))

(test-case "debug protocol: historical FLOAD pending breakpoints & uncaught exception"
  (with-temp-dir
    (lambda (dir)
      (define lib-path (path->string (build-path dir "lib.mud")))
      (define main-path (path->string (build-path dir "main.mud")))
      (call-with-output-file lib-path
        (lambda (p)
          (display "<DEFINE BOOM (X)\n" p)
          (display "  </ .X 0>>\n" p)))
      (call-with-output-file main-path
        (lambda (p)
          (display "<FLOAD \"lib.mud\">\n" p)
          (display "<BOOM 5>\n" p)))

      (define-values (c2s-in c2s-out) (make-pipe))
      (define-values (s2c-in s2c-out) (make-pipe))
      (define srv (thread (lambda () (run-debug-protocol! c2s-in s2c-out))))

      (send-frame! c2s-out (hasheq 'id "1" 'op "initialize" 'protocolVersion "1.0"))
      (recv-until-response! s2c-in "1")
      (wait-for-event! s2c-in "initialized")

      (send-frame! c2s-out (hasheq 'id "2" 'op "launch" 'mode "fload-loader"
                                   'rootDir (path->string dir) 'entryFile main-path))
      (recv-until-response! s2c-in "2")

      ;; Pending breakpoint in lib.mud before it is FLOADed
      (send-frame! c2s-out (hasheq 'id "3" 'op "setBreakpoints" 'source lib-path 'lines '(2)))
      (define-values (r3 _3) (recv-until-response! s2c-in "3"))
      (check-equal? (hash-ref (car (hash-ref (hash-ref r3 'result) 'breakpoints)) 'status) "pending")

      (send-frame! c2s-out (hasheq 'id "4" 'op "configurationDone"))
      (recv-until-response! s2c-in "4")

      ;; Stops on breakpoint in lib.mud line 2, then continues into division-by-zero exception
      (define stop-bp (wait-for-event! s2c-in "stopped"))
      (check-equal? (hash-ref stop-bp 'reason) "breakpoint")

      (send-frame! c2s-out (hasheq 'id "5" 'op "continue"))
      (recv-until-response! s2c-in "5")

      (define stop-exc (wait-for-event! s2c-in "stopped"))
      (check-equal? (hash-ref stop-exc 'reason) "exception")

      (send-frame! c2s-out (hasheq 'id "6" 'op "continue"))
      (recv-until-response! s2c-in "6")
      (define exited (wait-for-event! s2c-in "exited"))
      (check-equal? (hash-ref exited 'exitCode) 1)

      (send-frame! c2s-out (hasheq 'id "7" 'op "terminate"))
      (recv-until-response! s2c-in "7")
      (close-output-port c2s-out)
      (sync srv))))
