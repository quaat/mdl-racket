#lang racket/base
;; Host-owned checkpoint slots. No MDL primitive imports this module.
(require racket/file racket/path racket/promise ffi/unsafe ffi/unsafe/port
         "../mdl/replay.rkt")

(provide save-slot! load-slot slot-path
         (struct-out exn:fail:save-store) current-save-store-fault)

;; #216 / ADR-0070. A recoverable host storage failure while a slot is
;; written: the directory is missing or no longer private, the slot is a
;; symbolic link, or a file-system operation (temporary file, write, fsync,
;; rename, directory fsync) fails. PHASE is 'before-replace when the
;; previous slot content is untouched, and 'after-replace when the new
;; content is already in place but could not be confirmed durable (the
;; directory fsync after the rename). Argument errors, the size limit and
;; security-guard refusals are not storage failures and keep their own
;; exceptions.
(struct exn:fail:save-store exn:fail (phase) #:transparent)
(define (store-failure phase fmt . args)
  (raise (exn:fail:save-store (apply format (string-append "save-slot!: " fmt) args)
                              (current-continuation-marks) phase)))

;; Test-only fault injection: #f, or a procedure called with each phase
;; symbol ('start 'temporary 'write 'fsync 'rename 'directory-fsync) just
;; before that step. It may raise exn:fail:filesystem to simulate the host
;; failing at that step. Launchers never set it.
(define current-save-store-fault (make-parameter #f))
(define (fault-point phase)
  (define hook (current-save-store-fault))
  (when hook (hook phase)))

(define max-bytes (hash-ref replay-limits 'bytes))
(define libc (delay (ffi-lib #f)))
(define fsync-fd (delay (get-ffi-obj "fsync" (force libc) (_fun _int -> _int))))
(define open-fd (delay (get-ffi-obj "open" (force libc) (_fun _string _int -> _int))))
(define close-fd (delay (get-ffi-obj "close" (force libc) (_fun _int -> _int))))

(define (sync-fd! fd what phase)
  (unless (zero? ((force fsync-fd) fd)) (store-failure phase "fsync failed for ~a" what)))
(define (sync-directory! dir)
  (define fd ((force open-fd) (path->string (path->complete-path dir)) 0))
  (when (< fd 0) (store-failure 'after-replace "cannot open save directory for fsync: ~a" dir))
  (dynamic-wind void
                (lambda () (sync-fd! fd dir 'after-replace))
                (lambda () ((force close-fd) fd))))

(define (slot-path dir slot)
  (unless (path-string? dir) (raise-argument-error 'slot-path "path-string?" dir))
  (unless (and (string? slot)
               (<= 1 (string-length slot) 64)
               (regexp-match? #px"^[A-Za-z0-9][A-Za-z0-9_-]*$" slot))
    (error 'slot-path "invalid save slot ~e (use 1-64 ASCII letters, digits, _ or -, starting with a letter or digit)" slot))
  (build-path dir (string-append slot ".save")))

(define (check-directory! who dir [fail (lambda (fmt . args) (apply error who fmt args))])
  (unless (directory-exists? dir) (fail "save directory does not exist: ~a" dir))
  (unless (= (bitwise-and (file-or-directory-permissions dir 'bits) #o777) #o700)
    (fail "save directory must be private (mode 0700): ~a" dir)))
(define (check-link! who path [fail (lambda (fmt . args) (apply error who fmt args))])
  (when (link-exists? path) (fail "save slot is a symbolic link: ~a" path)))
(define (fail-before-replace fmt . args) (apply store-failure 'before-replace fmt args))
;; Runs THUNK, turning a file-system exception into a storage failure of PHASE.
(define (as-storage phase thunk)
  (with-handlers ([exn:fail:filesystem?
                   (lambda (e) (store-failure phase "~a" (exn-message e)))])
    (thunk)))

;; HOST-GUARD is captured by the launcher before the MDL session starts.
;; Only the short file operation runs under it; game evaluation remains under
;; replay.rkt's no-write guard. A caller outside a game may omit the keyword.
(define (save-slot! dir slot bs #:host-guard [host-guard #f])
  (define target (slot-path dir slot))
  (unless (bytes? bs) (raise-argument-error 'save-slot! "bytes?" bs))
  (when (> (bytes-length bs) max-bytes)
    (error 'save-slot! "checkpoint exceeds ~a bytes" max-bytes))
  (parameterize ([current-security-guard (or host-guard (current-security-guard))])
    (as-storage 'before-replace
                (lambda ()
                  (fault-point 'start)
                  (check-directory! 'save-slot! dir fail-before-replace)
                  (check-link! 'save-slot! target fail-before-replace)))
    (define tmp
      (as-storage 'before-replace
                  (lambda ()
                    (fault-point 'temporary)
                    (make-temporary-file ".mdl-zork-save-~a.tmp" #f dir))))
    (dynamic-wind
     void
     (lambda ()
       (as-storage 'before-replace
                   (lambda ()
                     (file-or-directory-permissions tmp #o600)
                     (define out (open-output-file tmp #:exists 'truncate))
                     (dynamic-wind void
                                   (lambda ()
                                     (fault-point 'write)
                                     (write-bytes bs out)
                                     (flush-output out)
                                     (fault-point 'fsync)
                                     (sync-fd! (unsafe-port->file-descriptor out) tmp
                                               'before-replace))
                                   (lambda () (close-output-port out)))
                     (check-link! 'save-slot! target fail-before-replace)
                     (fault-point 'rename)
                     (rename-file-or-directory tmp target #t)))
       (as-storage 'after-replace
                   (lambda ()
                     (fault-point 'directory-fsync)
                     (sync-directory! dir))))
     ;; Best effort: a cleanup failure must not replace the error above. A
     ;; temporary file left behind this way is named .mdl-zork-save-*.tmp and
     ;; is never read.
     (lambda () (with-handlers ([exn:fail:filesystem? void])
                  (when (file-exists? tmp) (delete-file tmp)))))))

(define (load-slot dir slot)
  (define target (slot-path dir slot))
  (check-directory! 'load-slot dir)
  (check-link! 'load-slot target)
  (unless (file-exists? target) (error 'load-slot "save slot does not exist: ~a" slot))
  (define bs (call-with-input-file target (lambda (in) (read-bytes (add1 max-bytes) in))))
  (when (or (eof-object? bs) (> (bytes-length bs) max-bytes))
    (error 'load-slot "empty or oversized save slot: ~a" slot))
  bs)
