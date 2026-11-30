#lang racket/base
;; Verification of the pinned December 1977 game directory (#214 A1.1).
;;
;;   racket zork/sources.rkt [--source-root DIR]
;;
;; Checks, by SHA-256, the 13 files of the game's FLOAD chain
;; (pinned-game-manifest.rkt) and the two read-only HELP/INFO files
;; (read-only-file-specs.rkt, the list game-files.rkt gives the sessions), and
;; that the manifest's commit is the mdlzork pin in sources.lock.json. The lists
;; are the trusted manifests the launcher and the game-save adapter already
;; use; nothing here derives a hash from the files being checked. The game
;; directory, its MDL subdirectory and each pinned file must not be symbolic
;; links (the session loader refuses linked directories too).
;;
;; `make sources` runs this right after fetching, before any test library is
;; installed, so it depends on racket/base and json only (not on the MDL
;; runtime). Exit 0 when everything verifies, 1 otherwise (each problem on
;; stderr), 2 for a usage error. Read-only: it never writes, fetches or repairs.
(require racket/cmdline racket/list racket/runtime-path json
         (only-in file/sha1 bytes->hex-string)
         (only-in "pinned-game-manifest.rkt" pinned-game-files pinned-game-commit)
         (only-in "read-only-file-specs.rkt" zork-read-only-file-specs))
(provide game-sources-problems game-sources-lock-problems
         default-game-source-files default-game-extra-files
         default-game-source-root)

;; Same location as zork-default-source-root in persistence.rkt (a test checks
;; that the two agree).
(define-runtime-path default-game-source-root
  "../.cache/upstream/mdlzork/mdlzork_771212/patched_confusion")
(define-runtime-path sources-lock "../sources.lock.json")

;; ((relative-path sha256) ...): the 13 FLOAD-chain files.
(define (default-game-source-files) pinned-game-files)

;; ((relative-path sha256) ...): MDL/MADADV.HELP and MDL/MADADV.INFO, resolved
;; as the launcher resolves them (directory MDL, NAME1.NAME2).
(define (default-game-extra-files)
  (for/list ([spec (in-list zork-read-only-file-specs)])
    (list (format "~a/~a.~a" (list-ref spec 3) (list-ref spec 0) (list-ref spec 1))
          (list-ref spec 4))))

(define (file-sha256 p)
  (call-with-input-file p (lambda (in) (bytes->hex-string (sha256-bytes in)))))

(define (show p) (path->string (simplify-path p #f)))

;; The relative directories between ROOT and REL's file ("MDL" for
;; "MDL/MADADV.HELP"), each of which must be a real directory.
(define (parent-dirs rel)
  (define parts (explode-path rel))
  (for/list ([i (in-range 1 (length parts))])
    (apply build-path (take parts i))))

;; One problem string per missing, linked, unreadable or changed file. A
;; missing, linked or non-directory root is a single problem.
(define (game-sources-problems root
                               #:files [files (default-game-source-files)]
                               #:extra-files [extra (default-game-extra-files)])
  (cond
    [(link-exists? root)
     (list (format "the game directory is a symbolic link: ~a" (show root)))]
    [(file-exists? root)
     (list (format "the game directory is a file, not a directory: ~a" (show root)))]
    [(not (directory-exists? root))
     (list (format "the pinned game directory is missing: ~a" (show root)))]
    [else
     (define entries (append files extra))
     (define linked-dirs
       (remove-duplicates
        (for*/list ([e (in-list entries)]
                    [d (in-list (parent-dirs (first e)))]
                    #:when (link-exists? (build-path root d)))
          d)))
     (define (under-linked-dir? rel)
       (for/or ([d (in-list (parent-dirs rel))]) (member d linked-dirs)))
     (define (check rel sha)
       (define p (build-path root rel))
       (cond
         [(under-linked-dir? rel) #f] ; reported once for the directory
         [(link-exists? p) (format "~a: is a symbolic link, not a pinned file" rel)]
         [(directory-exists? p) (format "~a: is a directory, not a pinned file" rel)]
         [(not (file-exists? p)) (format "~a: missing" rel)]
         [else
          (with-handlers ([exn:fail:filesystem?
                           (lambda (e) (format "~a: unreadable (~a)" rel (exn-message e)))])
            (define actual (file-sha256 p))
            (and (not (equal? actual sha))
                 (format "~a: hash mismatch (expected ~a, found ~a)" rel sha actual)))]))
     (append
      (for/list ([d (in-list linked-dirs)])
        (format "~a: is a symbolic link, not a directory of the pinned checkout" (path->string d)))
      (filter values (for/list ([e (in-list entries)]) (check (first e) (second e)))))]))

;; The manifest is versioned with the source pin; a lock that names another
;; mdlzork commit means the hashes describe different sources.
(define (game-sources-lock-problems #:lock [lock-path sources-lock])
  (define locked
    (with-handlers ([exn:fail? (lambda (e) e)])
      (hash-ref (hash-ref (call-with-input-file lock-path read-json) 'sources) 'mdlzork)))
  (cond
    [(exn? locked)
     (list (format "sources.lock.json cannot be read: ~a" (exn-message locked)))]
    [(not (and (hash? locked) (equal? (hash-ref locked 'commit #f) pinned-game-commit)))
     (list (format "sources.lock.json pins mdlzork ~a, but the game-file manifest is for ~a"
                   (and (hash? locked) (hash-ref locked 'commit #f)) pinned-game-commit))]
    [else '()]))

(module+ main
  (define root default-game-source-root)
  (define default-root? #t)
  (with-handlers ([exn:fail? (lambda (e)
                               (eprintf "~a\n" (exn-message e))
                               (exit 2))])
    (command-line
     #:program "verify-sources"
     #:once-each
     [("--source-root") dir "Game directory to verify (default: the fetched pinned directory)"
                        (when (equal? dir "") (error 'verify-sources "--source-root is empty"))
                        (set! default-root? #f)
                        (set! root (path->complete-path dir))]))
  (define lock-problems (game-sources-lock-problems))
  (define file-problems (game-sources-problems root))
  (define problems (append lock-problems file-problems))
  (cond
    [(null? problems)
     (printf "Verified ~a pinned game files (mdlzork ~a) in ~a\n"
             (+ (length (default-game-source-files)) (length (default-game-extra-files)))
             (substring pinned-game-commit 0 12)
             (show root))
     (exit 0)]
    [else
     (for ([p (in-list problems)]) (eprintf "verify-sources: ~a\n" p))
     (eprintf "verify-sources: ~a problem~a.\n" (length problems)
              (if (= 1 (length problems)) "" "s"))
     (when (and default-root? (pair? file-problems))
       (eprintf (string-append
                 "verify-sources: missing sources: run `make sources`. Changed files: `make sources` "
                 "never overwrites a modified checkout; restore it with git, or remove "
                 ".cache/upstream/mdlzork and run `make sources` again.\n")))
     (exit 1)]))
