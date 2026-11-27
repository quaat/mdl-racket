#lang racket/base
;; Host-owned checkpoint slots. No MDL primitive imports this module.
(require racket/file racket/path racket/promise ffi/unsafe ffi/unsafe/port
         "../mdl/replay.rkt")

(provide save-slot! load-slot slot-path)

(define max-bytes (hash-ref replay-limits 'bytes))
(define libc (delay (ffi-lib #f)))
(define fsync-fd (delay (get-ffi-obj "fsync" (force libc) (_fun _int -> _int))))
(define open-fd (delay (get-ffi-obj "open" (force libc) (_fun _string _int -> _int))))
(define close-fd (delay (get-ffi-obj "close" (force libc) (_fun _int -> _int))))

(define (sync-fd! fd what)
  (unless (zero? ((force fsync-fd) fd)) (error 'save-slot! "fsync failed for ~a" what)))
(define (sync-directory! dir)
  (define fd ((force open-fd) (path->string (path->complete-path dir)) 0))
  (when (< fd 0) (error 'save-slot! "cannot open save directory for fsync: ~a" dir))
  (dynamic-wind void (lambda () (sync-fd! fd dir)) (lambda () ((force close-fd) fd))))

(define (slot-path dir slot)
  (unless (path-string? dir) (raise-argument-error 'slot-path "path-string?" dir))
  (unless (and (string? slot)
               (<= 1 (string-length slot) 64)
               (regexp-match? #px"^[A-Za-z0-9][A-Za-z0-9_-]*$" slot))
    (error 'slot-path "invalid save slot ~e (use 1-64 ASCII letters, digits, _ or -, starting with a letter or digit)" slot))
  (build-path dir (string-append slot ".save")))

(define (check-directory! who dir)
  (unless (directory-exists? dir) (error who "save directory does not exist: ~a" dir))
  (unless (= (bitwise-and (file-or-directory-permissions dir 'bits) #o777) #o700)
    (error who "save directory must be private (mode 0700): ~a" dir)))
(define (check-link! who path)
  (when (link-exists? path) (error who "save slot is a symbolic link: ~a" path)))

;; HOST-GUARD is captured by the launcher before the MDL session starts.
;; Only the short file operation runs under it; game evaluation remains under
;; replay.rkt's no-write guard. A caller outside a game may omit the keyword.
(define (save-slot! dir slot bs #:host-guard [host-guard #f])
  (define target (slot-path dir slot))
  (unless (bytes? bs) (raise-argument-error 'save-slot! "bytes?" bs))
  (when (> (bytes-length bs) max-bytes)
    (error 'save-slot! "checkpoint exceeds ~a bytes" max-bytes))
  (parameterize ([current-security-guard (or host-guard (current-security-guard))])
    (check-directory! 'save-slot! dir)
    (check-link! 'save-slot! target)
    (define tmp (make-temporary-file ".mdl-zork-save-~a.tmp" #f dir))
    (dynamic-wind
     void
     (lambda ()
       (file-or-directory-permissions tmp #o600)
       (define out (open-output-file tmp #:exists 'truncate))
       (dynamic-wind void
                     (lambda ()
                       (write-bytes bs out)
                       (flush-output out)
                       (sync-fd! (unsafe-port->file-descriptor out) tmp))
                     (lambda () (close-output-port out)))
       (check-link! 'save-slot! target)
       (rename-file-or-directory tmp target #t)
       (sync-directory! dir))
     (lambda () (when (file-exists? tmp) (delete-file tmp))))))

(define (load-slot dir slot)
  (define target (slot-path dir slot))
  (check-directory! 'load-slot dir)
  (check-link! 'load-slot target)
  (unless (file-exists? target) (error 'load-slot "save slot does not exist: ~a" slot))
  (define bs (call-with-input-file target (lambda (in) (read-bytes (add1 max-bytes) in))))
  (when (or (eof-object? bs) (> (bytes-length bs) max-bytes))
    (error 'load-slot "empty or oversized save slot: ~a" slot))
  bs)
