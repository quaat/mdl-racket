#lang racket/base
;; Verification of the pinned December 1977 game files at acquisition
;; (#214 A1.1): the 13 files of the FLOAD chain (zork/pinned-game-manifest.rkt)
;; and the two read-only HELP/INFO files (zork/game-files.rkt), by SHA-256
;; (and size for HELP/INFO). Synthetic cases run everywhere; the case against
;; the real pinned directory runs only with MDL_PINNED_SOURCES=1
;; (`make test-historical`), where a missing source is a failure.
(require racket/file rackunit
         (only-in file/sha1 bytes->hex-string)
         "../zork/sources.rkt"
         (only-in "../zork/pinned-game-manifest.rkt" pinned-game-files)
         (only-in "../zork/game-files.rkt" zork-read-only-file-specs))

(define (sha256-hex bs) (bytes->hex-string (sha256-bytes bs)))

(define (with-root files proc)
  (define root (make-temporary-file "game-sources-~a" 'directory))
  (dynamic-wind
   void
   (lambda ()
     (for ([f (in-list files)])
       (define p (build-path root (car f)))
       (make-directory* (let-values ([(base _n _d) (split-path p)]) base))
       (call-with-output-file p (lambda (o) (write-bytes (cdr f) o))))
     (proc root))
   (lambda () (delete-directory/files root))))

(define a #"<DEFINE A () 1>\r\n")
(define b #"<DEFINE B () 2>\r\n")
(define h #"help text\r\n")
(define spec-files (list (list "A.mud" (sha256-hex a)) (list "B.mud" (sha256-hex b))))
(define spec-extra (list (list "MDL/MADADV.HELP" (sha256-hex h) (bytes-length h))))

(define (verify root)
  (game-sources-problems root #:files spec-files #:extra-files spec-extra))

(test-case "all files present with pinned hashes: no problems"
  (with-root (list (cons "A.mud" a) (cons "B.mud" b) (cons "MDL/MADADV.HELP" h))
    (lambda (root) (check-equal? (verify root) '()))))

(test-case "a missing directory is one problem naming it"
  (define problems (verify (build-path (find-system-path 'temp-dir) "no-such-game-dir-214")))
  (check-equal? (length problems) 1)
  (check-regexp-match #rx"directory is missing" (car problems)))

(test-case "a missing file and a changed file are both reported by name"
  (with-root (list (cons "A.mud" #"<DEFINE A () 3>\r\n") (cons "MDL/MADADV.HELP" h))
    (lambda (root)
      (define problems (verify root))
      (check-equal? (length problems) 2)
      (check-true (for/or ([p problems]) (and (regexp-match? #rx"A\\.mud" p)
                                              (regexp-match? #rx"hash mismatch" p))))
      (check-true (for/or ([p problems]) (and (regexp-match? #rx"B\\.mud" p)
                                              (regexp-match? #rx"missing" p)))))))

(test-case "a HELP/INFO file of the right hash but wrong size cannot occur; a wrong size is reported"
  (define h2 #"help text, changed\r\n")
  (with-root (list (cons "A.mud" a) (cons "B.mud" b) (cons "MDL/MADADV.HELP" h2))
    (lambda (root)
      (define problems (verify root))
      (check-equal? (length problems) 1)
      (check-regexp-match #rx"MADADV\\.HELP" (car problems)))))

(test-case "a symbolic link in place of a pinned file is refused"
  (with-root (list (cons "A.mud" a) (cons "real-B" b) (cons "MDL/MADADV.HELP" h))
    (lambda (root)
      (make-file-or-directory-link (build-path root "real-B") (build-path root "B.mud"))
      (define problems (verify root))
      (check-equal? (length problems) 1)
      (check-regexp-match #rx"B\\.mud.*symbolic link" (car problems)))))

(test-case "the default lists are the trusted manifests: 13 game files and 2 HELP/INFO files"
  (check-equal? (length (default-game-source-files)) 13)
  (check-equal? (default-game-source-files) pinned-game-files)
  (check-equal? (map car (default-game-extra-files)) '("MDL/MADADV.HELP" "MDL/MADADV.INFO"))
  (check-equal? (for/list ([s zork-read-only-file-specs]) (list-ref s 4))
                (map cadr (default-game-extra-files))))

(test-case "the manifest's commit is the mdlzork pin in sources.lock.json"
  (check-equal? (game-sources-lock-problems) '()))

(when (equal? (getenv "MDL_PINNED_SOURCES") "1")
  (test-case "the fetched pinned game directory verifies"
    (check-equal? (game-sources-problems default-game-source-root) '())))
