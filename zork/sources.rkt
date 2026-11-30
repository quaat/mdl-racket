#lang racket/base
;; Verification of the pinned December 1977 game directory (#214 A1.1).
;;
;;   racket zork/sources.rkt [--source-root DIR]
;;
;; Checks, by SHA-256, the 13 files of the game's FLOAD chain
;; (pinned-game-manifest.rkt) and the two read-only HELP/INFO files with their
;; sizes (game-files.rkt), and that the manifest's commit is the mdlzork pin in
;; sources.lock.json. The lists are the trusted manifests the launcher and the
;; game-save adapter already use; nothing here derives a hash from the files
;; being checked. Exit 0 when every file verifies, 1 otherwise (each problem on
;; stderr), 2 for a usage error. Read-only: it never writes, fetches or repairs.
(require racket/cmdline racket/list racket/string
         (only-in file/sha1 bytes->hex-string)
         (only-in "persistence.rkt" zork-default-source-root zork-upstream)
         (only-in "pinned-game-manifest.rkt" pinned-game-files pinned-game-commit)
         (only-in "game-files.rkt" zork-read-only-file-specs))
(provide game-sources-problems game-sources-lock-problems
         default-game-source-files default-game-extra-files
         (rename-out [zork-default-source-root default-game-source-root]))

;; ((relative-path sha256) ...): the 13 FLOAD-chain files.
(define (default-game-source-files) pinned-game-files)

;; ((relative-path sha256 size) ...): MDL/MADADV.HELP and MDL/MADADV.INFO,
;; resolved as the launcher resolves them (directory MDL, NAME1.NAME2).
(define (default-game-extra-files)
  (for/list ([spec (in-list zork-read-only-file-specs)])
    (list (format "~a/~a.~a" (list-ref spec 3) (list-ref spec 0) (list-ref spec 1))
          (list-ref spec 4) (list-ref spec 5))))

(define (file-sha256 p)
  (call-with-input-file p (lambda (in) (bytes->hex-string (sha256-bytes in)))))

;; One problem string per missing, linked, unreadable or changed file. A
;; missing directory is a single problem (nothing else can be checked).
(define (game-sources-problems root
                               #:files [files (default-game-source-files)]
                               #:extra-files [extra (default-game-extra-files)])
  (cond
    [(not (directory-exists? root))
     (list (format "the pinned game directory is missing: ~a" (path->string (simplify-path root))))]
    [else
     (define (check rel sha size)
       (define p (build-path root rel))
       (cond
         [(link-exists? p) (format "~a: is a symbolic link, not a pinned file" rel)]
         [(not (file-exists? p)) (format "~a: missing" rel)]
         [else
          (with-handlers ([exn:fail:filesystem?
                           (lambda (e) (format "~a: unreadable (~a)" rel (exn-message e)))])
            (define actual (file-sha256 p))
            (cond
              [(not (equal? actual sha))
               (format "~a: hash mismatch (expected ~a, found ~a)" rel sha actual)]
              [(and size (not (= size (file-size p))))
               (format "~a: size mismatch (expected ~a bytes, found ~a)" rel size (file-size p))]
              [else #f]))]))
     (filter values
             (append (for/list ([f (in-list files)]) (check (first f) (second f) #f))
                     (for/list ([f (in-list extra)]) (check (first f) (second f) (third f)))))]))

;; The manifest is versioned with the source pin; a lock that names another
;; mdlzork commit means the hashes describe different sources.
(define (game-sources-lock-problems)
  (define locked (hash-ref (zork-upstream) 'mdlzork #f))
  (if (equal? locked pinned-game-commit)
      '()
      (list (format "sources.lock.json pins mdlzork ~a, but the game-file manifest is for ~a"
                    locked pinned-game-commit))))

(module+ main
  (define root zork-default-source-root)
  (with-handlers ([exn:fail? (lambda (e)
                               (eprintf "~a\n" (exn-message e))
                               (exit 2))])
    (command-line
     #:program "verify-sources"
     #:once-each
     [("--source-root") dir "Game directory to verify (default: the fetched pinned directory)"
                        (set! root (path->complete-path dir))]))
  (define problems (append (game-sources-lock-problems) (game-sources-problems root)))
  (cond
    [(null? problems)
     (printf "Verified ~a pinned game files (mdlzork ~a) in ~a\n"
             (+ (length (default-game-source-files)) (length (default-game-extra-files)))
             (substring pinned-game-commit 0 12)
             (path->string (simplify-path root)))
     (exit 0)]
    [else
     (for ([p (in-list problems)]) (eprintf "verify-sources: ~a\n" p))
     (eprintf (string-append
               "verify-sources: ~a problem~a. Missing sources: run `make sources`. "
               "Changed files: `make sources` never overwrites a modified checkout; restore it "
               "with git, or remove .cache/upstream/mdlzork and run `make sources` again.\n")
              (length problems) (if (= 1 (length problems)) "" "s"))
     (exit 1)]))
