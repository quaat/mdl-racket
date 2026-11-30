#lang racket/base
(require rackunit racket/file racket/path "../zork/save-store.rkt" "../mdl/replay.rkt")

(define dir (make-temporary-file "mdl-c2-store-~a" 'directory))
(file-or-directory-permissions dir #o700)
(define (raise-injected phase)
  (raise (exn:fail:filesystem (format "injected ~a failure" phase)
                              (current-continuation-marks))))
(dynamic-wind
 void
 (lambda ()
   (for ([bad '("" ".." "." "a/b" "a\\b" "-bad" "a b" "/tmp/out")])
     (check-exn exn:fail? (lambda () (save-slot! dir bad #"x"))))
   (check-exn exn:fail? (lambda () (save-slot! dir (make-string 65 #\a) #"x")))
   (check-exn exn:fail? (lambda () (save-slot! dir "big" (make-bytes (add1 (hash-ref replay-limits 'bytes)) 0))))
   (check-equal? (directory-list dir) '())
   (file-or-directory-permissions dir #o777)
   (check-exn #rx"private" (lambda () (save-slot! dir "unsafe" #"x")))
   (check-equal? (directory-list dir) '())
   (file-or-directory-permissions dir #o500)
   (check-exn #rx"0700" (lambda () (save-slot! dir "no-write" #"x")))
   (check-equal? (directory-list dir) '())
   (file-or-directory-permissions dir #o700)
   (save-slot! dir "slot_1" #"first")
   (check-equal? (load-slot dir "slot_1") #"first")
   (save-slot! dir "slot_1" #"second")
   (check-equal? (load-slot dir "slot_1") #"second")
   (define cannot-rename
     (make-security-guard
      (current-security-guard)
      (lambda (who _path _modes)
        (when (eq? who 'rename-file-or-directory)
          (error 'save-store-test "rename refused")))
      void))
   ;; A security-guard denial is a policy refusal, not a storage failure:
   ;; it stays a plain host error (#216, ADR-0070).
   (check-exn (lambda (e) (and (exn:fail? e) (not (exn:fail:save-store? e))
                               (regexp-match? #rx"rename refused" (exn-message e))))
              (lambda () (save-slot! dir "slot_1" #"replacement" #:host-guard cannot-rename)))
   (check-equal? (load-slot dir "slot_1") #"second")
   (check-equal? (directory-list dir) (list (string->path "slot_1.save")))
   (check-equal? (file-or-directory-permissions (build-path dir "slot_1.save") 'bits) #o600)
   ;; #216 / ADR-0070: a recoverable storage failure is exn:fail:save-store.
   ;; Before the rename it leaves the previous save and no temporary file;
   ;; after the rename (directory fsync) it says the new save is in place
   ;; but not confirmed durable.
   (for ([phase '(start temporary write fsync rename)])
     (define e
       (with-handlers ([exn:fail:save-store? values])
         (parameterize ([current-save-store-fault
                         (lambda (p) (when (eq? p phase) (raise-injected p)))])
           (save-slot! dir "slot_1" #"injected"))
         #f))
     (check-true (exn:fail:save-store? e) (format "phase ~a" phase))
     (check-eq? (exn:fail:save-store-phase e) 'before-replace (format "phase ~a" phase))
     (check-regexp-match #rx"injected" (exn-message e))
     (check-equal? (load-slot dir "slot_1") #"second" (format "phase ~a" phase))
     (check-equal? (directory-list dir) (list (string->path "slot_1.save"))))
   (define after
     (with-handlers ([exn:fail:save-store? values])
       (parameterize ([current-save-store-fault
                       (lambda (p) (when (eq? p 'directory-fsync) (raise-injected p)))])
         (save-slot! dir "slot_1" #"third"))
       #f))
   (check-eq? (exn:fail:save-store-phase after) 'after-replace)
   (check-equal? (load-slot dir "slot_1") #"third")
   (save-slot! dir "slot_1" #"second")
   ;; The directory's mode changing after launch is a storage failure too.
   (file-or-directory-permissions dir #o755)
   (check-exn (lambda (e) (and (exn:fail:save-store? e)
                               (eq? (exn:fail:save-store-phase e) 'before-replace)))
              (lambda () (save-slot! dir "slot_1" #"x")))
   (file-or-directory-permissions dir #o700)
   (check-equal? (load-slot dir "slot_1") #"second")
   ;; Programming errors and limits are not storage failures.
   (check-exn (lambda (e) (and (exn:fail:contract? e) (not (exn:fail:save-store? e))))
              (lambda () (save-slot! dir "slot_1" "not bytes")))
   (check-exn (lambda (e) (and (exn:fail? e) (not (exn:fail:save-store? e))))
              (lambda () (save-slot! dir "slot_1"
                                     (make-bytes (add1 (hash-ref replay-limits 'bytes)) 0))))
   (check-equal? (load-slot dir "slot_1") #"second")
   ;; The classification relies on the VM raising exn:fail:filesystem for a
   ;; failed port write (ENOSPC); checked on whichever VM runs this test.
   (when (file-exists? "/dev/full")
     (check-exn exn:fail:filesystem?
                (lambda ()
                  (call-with-output-file "/dev/full" #:exists 'append
                    (lambda (o) (write-bytes (make-bytes 65536 65) o) (flush-output o))))))
   (check-exn exn:fail? (lambda () (load-slot dir "missing")))
   (define outside (make-temporary-file "mdl-c2-outside-~a"))
   (delete-file (build-path dir "slot_1.save"))
   (make-file-or-directory-link outside (build-path dir "slot_1.save"))
   (check-exn exn:fail? (lambda () (load-slot dir "slot_1")))
   (check-exn exn:fail:save-store? (lambda () (save-slot! dir "slot_1" #"x")))
   (delete-file outside))
 (lambda () (delete-directory/files dir)))
