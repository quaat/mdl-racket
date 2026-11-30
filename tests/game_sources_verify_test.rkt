#lang racket/base
;; Verification of the pinned December 1977 game files at acquisition
;; (#214 A1.1): the 13 files of the FLOAD chain (zork/pinned-game-manifest.rkt)
;; and the two read-only HELP/INFO files (zork/read-only-file-specs.rkt), by
;; SHA-256. Synthetic cases run everywhere; the case against the real pinned
;; directory runs only with MDL_PINNED_SOURCES=1 (`make test-historical`),
;; where a missing source is a failure.
(require racket/file racket/path racket/port racket/system racket/runtime-path rackunit
         compiler/find-exe
         (only-in file/sha1 bytes->hex-string)
         "../zork/sources.rkt"
         (only-in "../zork/persistence.rkt" zork-default-source-root)
         (only-in "../zork/pinned-game-manifest.rkt" pinned-game-files)
         (only-in "../zork/game-files.rkt" zork-read-only-file-specs))

(define-runtime-path sources-module "../zork/sources.rkt")
(define-runtime-path core-module "../mdl/runtime/core.rkt")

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
(define spec-extra (list (list "MDL/MADADV.HELP" (sha256-hex h))))
(define good (list (cons "A.mud" a) (cons "B.mud" b) (cons "MDL/MADADV.HELP" h)))

(define (verify root)
  (game-sources-problems root #:files spec-files #:extra-files spec-extra))

(define (one-problem-matching rx problems)
  (check-equal? (length problems) 1 (format "problems: ~s" problems))
  (check-regexp-match rx (car problems)))

(test-case "all files present with pinned hashes: no problems"
  (with-root good (lambda (root) (check-equal? (verify root) '()))))

(test-case "a missing directory is one problem naming it"
  (with-root '()
    (lambda (tmp)
      (one-problem-matching #rx"directory is missing" (verify (build-path tmp "absent"))))))

(test-case "a file given as the game directory is one problem"
  (with-root good
    (lambda (root)
      (one-problem-matching #rx"is a file, not a directory" (verify (build-path root "A.mud"))))))

(test-case "a missing file and a changed file are both reported by name"
  (with-root (list (cons "A.mud" #"<DEFINE A () 3>\r\n") (cons "MDL/MADADV.HELP" h))
    (lambda (root)
      (define problems (verify root))
      (check-equal? (length problems) 2)
      (check-true (for/or ([p problems]) (and (regexp-match? #rx"A\\.mud" p)
                                              (regexp-match? #rx"hash mismatch" p))))
      (check-true (for/or ([p problems]) (and (regexp-match? #rx"B\\.mud" p)
                                              (regexp-match? #rx"missing" p)))))))

(test-case "a changed HELP/INFO file is reported by its MDL path"
  (with-root (list (cons "A.mud" a) (cons "B.mud" b) (cons "MDL/MADADV.HELP" #"help, changed\r\n"))
    (lambda (root)
      (one-problem-matching #rx"MDL/MADADV\\.HELP: hash mismatch" (verify root)))))

(test-case "a directory in place of a pinned file is reported as such"
  (with-root (list (cons "A.mud" a) (cons "B.mud/x" b) (cons "MDL/MADADV.HELP" h))
    (lambda (root)
      (one-problem-matching #rx"B\\.mud: is a directory" (verify root)))))

(test-case "a symbolic link in place of a pinned file is refused"
  (with-root (list (cons "A.mud" a) (cons "real-B" b) (cons "MDL/MADADV.HELP" h))
    (lambda (root)
      (make-file-or-directory-link (build-path root "real-B") (build-path root "B.mud"))
      (one-problem-matching #rx"B\\.mud: is a symbolic link" (verify root)))))

(test-case "a symbolic link in place of the MDL directory is refused, even with good contents"
  (with-root (list (cons "A.mud" a) (cons "B.mud" b) (cons "real-MDL/MADADV.HELP" h))
    (lambda (root)
      (make-file-or-directory-link (build-path root "real-MDL") (build-path root "MDL"))
      (one-problem-matching #rx"^MDL: is a symbolic link" (verify root)))))

(test-case "a symbolic link as the game directory is refused, even with good contents"
  (with-root good
    (lambda (root)
      (define link (build-path (path-only root) (format "~a-link" (file-name-from-path root))))
      (make-file-or-directory-link root link)
      (dynamic-wind void
                    (lambda () (one-problem-matching #rx"is a symbolic link" (verify link)))
                    (lambda () (delete-file link))))))


(test-case "the default lists are the trusted manifests: 13 game files and 2 HELP/INFO files"
  (check-equal? (length (default-game-source-files)) 13)
  (check-equal? (default-game-source-files) pinned-game-files)
  (check-equal? (map car (default-game-extra-files)) '("MDL/MADADV.HELP" "MDL/MADADV.INFO"))
  (check-equal? (for/list ([s zork-read-only-file-specs]) (list-ref s 4))
                (map cadr (default-game-extra-files))))

(test-case "the verifier's default root is the launcher's pinned game directory"
  (check-equal? (simplify-path default-game-source-root) (simplify-path zork-default-source-root)))

(test-case "the manifest's commit is the mdlzork pin in sources.lock.json"
  (check-equal? (game-sources-lock-problems) '()))

(test-case "an unreadable or foreign lock file is a problem, not a crash"
  (with-root (list (cons "bad.json" #"{\"sources\": ") (cons "other.json" #"{\"sources\": {\"mdlzork\": {\"commit\": \"0000\"}}}"))
    (lambda (root)
      (one-problem-matching #rx"cannot be read" (game-sources-lock-problems #:lock (build-path root "bad.json")))
      (one-problem-matching #rx"pins mdlzork 0000" (game-sources-lock-problems #:lock (build-path root "other.json"))))))

;; The command line and its exit codes, in a separate process.
(define (run-cli . args)
  (define out (open-output-string))
  (define err (open-output-string))
  (define status
    (parameterize ([current-output-port out] [current-error-port err]
                   [current-input-port (open-input-string "")])
      (apply system*/exit-code (find-exe) (path->string sources-module) args)))
  (values status (get-output-string out) (get-output-string err)))

(test-case "CLI: a missing --source-root exits 1 with the problem on stderr"
  (with-root '()
    (lambda (tmp)
      (define-values (status out err) (run-cli "--source-root" (path->string (build-path tmp "absent"))))
      (check-equal? status 1)
      (check-equal? out "")
      (check-regexp-match #rx"verify-sources: the pinned game directory is missing" err)
      ;; the `make sources` hint is for the default directory only
      (check-false (regexp-match? #rx"make sources" err)))))

(test-case "CLI: usage errors exit 2"
  (define-values (s1 _o1 _e1) (run-cli "--bogus"))
  (check-equal? s1 2)
  (define-values (s2 _o2 e2) (run-cli "--source-root" ""))
  (check-equal? s2 2)
  (check-regexp-match #rx"--source-root is empty" e2))

;; `make sources` runs before CI installs compatibility-lib (reference.yml),
;; so the verifier must not load the MDL runtime (which needs racket/mpair).
(test-case "the verifier loads neither the MDL runtime nor compatibility-lib"
  (define-values (status _out err)
    (let ([out (open-output-string)] [err (open-output-string)])
      (define st
        (parameterize ([current-output-port out] [current-error-port err])
          (system*/exit-code
           (find-exe) "-l" "racket/base" "-e"
           (format "(dynamic-require (string->path ~s) #f) (exit (if (or (module-declared? 'racket/mpair #f) (module-declared? (string->path ~s) #f)) 1 0))"
                   (path->string sources-module) (path->string (simplify-path core-module))))))
      (values st (get-output-string out) (get-output-string err))))
  (check-equal? status 0 err))

(when (equal? (getenv "MDL_PINNED_SOURCES") "1")
  (test-case "the fetched pinned game directory verifies"
    (check-equal? (game-sources-problems default-game-source-root) '()))
  (test-case "CLI: the fetched pinned game directory verifies, exit 0"
    (define-values (status out _err) (run-cli))
    (check-equal? status 0)
    (check-regexp-match #rx"^Verified 15 pinned game files" out)))
