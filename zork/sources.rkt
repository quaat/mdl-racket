#lang racket/base
;; The pinned December 1977 game directory: verification (#214 A1.1) and,
;; for players, acquisition in Racket (#214 A1.2, A1.6; ADR-0069).
;;
;;   racket zork/sources.rkt [--source-root DIR]        verify (`make sources`)
;;   racket -l zork/sources -- fetch [--update]         acquire mdlzork, then verify
;;
;; Verification checks, by SHA-256, the 13 files of the game's FLOAD chain
;; (pinned-game-manifest.rkt) and the two read-only HELP/INFO files
;; (read-only-file-specs.rkt, the list game-files.rkt gives the sessions), and
;; that the manifest's commit is the mdlzork pin in sources.lock.json. The lists
;; are the trusted manifests the launcher and the game-save adapter already
;; use; nothing here derives a hash from the files being checked. The game
;; directory, its MDL subdirectory and each pinned file must not be symbolic
;; links (the session loader refuses linked directories too). Verification is
;; read-only: it never writes, fetches or repairs.
;;
;; `fetch` is the player path: it needs git, not Python, and acquires only the
;; mdlzork pin (the game and Confusion), with the immutability checks of
;; scripts/fetch_sources.py (`make sources`, the developer path, which also
;; fetches mit_zork): clone with --no-checkout when the checkout is absent;
;; refuse a directory that is not a git repository, a remote other than the
;; lock's, a missing pinned commit (fetched only with --update) and a locally
;; modified checkout; check the pin out detached and confirm HEAD. A checkout
;; already clean and detached at the pin is left as it is, without contacting
;; the remote. Beyond the Python path (ADR-0069): one physical destination
;; path; git must find exactly that checkout, never an enclosing repository;
;; no line-ending conversion; the checkout must be clean before --update
;; fetches into it. git runs as a subprocess with explicit arguments, never
;; through a shell.
;;
;; `make sources` runs the verifier right after fetching, before any test
;; library is installed, so this module depends on base-collection libraries
;; only (not on racket/mpair or the MDL runtime). Exit 0 when everything
;; verifies, 1 for a verification or acquisition problem (each on stderr), 2
;; for a usage error or a missing prerequisite (git).
(require racket/cmdline racket/list racket/path racket/runtime-path racket/string racket/system json
         (only-in file/sha1 bytes->hex-string)
         (only-in "pinned-game-manifest.rkt" pinned-game-files pinned-game-commit)
         (only-in "read-only-file-specs.rkt" zork-read-only-file-specs))
(provide game-sources-problems game-sources-lock-problems
         default-game-source-files default-game-extra-files
         default-game-source-root
         ;; acquisition (A1.2)
         default-mdlzork-checkout default-game-subdirectory mdlzork-lock-source
         fetch-game-sources fetch-game-sources/report
         (struct-out game-sources-fetch)
         (struct-out exn:fail:game-sources))

;; Where the player fetcher puts the mdlzork checkout: the one destination
;; definition (a later source-root search, #214 A1.5, starts from here).
(define-runtime-path default-mdlzork-checkout "../.cache/upstream/mdlzork")

;; The game directory inside the mdlzork checkout.
(define default-game-subdirectory "mdlzork_771212/patched_confusion")

;; Same location as zork-default-source-root in persistence.rkt (a test checks
;; that the two agree).
(define default-game-source-root
  (build-path default-mdlzork-checkout default-game-subdirectory))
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

;; The URL and commit of the mdlzork pin, from sources.lock.json.
(define (mdlzork-lock-source #:lock [lock-path sources-lock])
  (define entry (hash-ref (hash-ref (call-with-input-file lock-path read-json) 'sources) 'mdlzork))
  (define url (hash-ref entry 'url #f))
  (define commit (hash-ref entry 'commit #f))
  (unless (and (string? url) (string? commit))
    (error 'sources.lock.json "the mdlzork entry needs a url and a commit string"))
  (values url commit))

;; ------------------------------------------------------------ acquisition

;; KIND names the failure (no-git, clone, not-repo, remote, fetch,
;; missing-commit, modified, interrupted, git, checkout, bad-commit); STATUS is the exit code the
;; command uses for it (2 for a missing prerequisite, 1 otherwise).
(struct exn:fail:game-sources exn:fail (kind status))

(define (acquisition-failure kind status fmt . args)
  (raise (exn:fail:game-sources (apply format fmt args) (current-continuation-marks) kind status)))

;; ACTION is cloned, checked-out (an existing checkout moved to the pin) or
;; unchanged (already clean at the pin: nothing fetched or written); ROOT is
;; the game directory; PROBLEMS is the verifier's list ('() when it verifies).
(struct game-sources-fetch (action root problems) #:transparent)

(define (short-commit c) (if (> (string-length c) 12) (substring c 0 12) c))

;; Creates DIR and its missing parents (as racket/file's make-directory*).
(define (make-parents! dir)
  (unless (directory-exists? dir)
    (define-values (parent _name _dir?) (split-path dir))
    (when (path? parent) (make-parents! parent))
    (make-directory dir)))

(define (locate-git git)
  (define p (or git (find-executable-path "git")))
  (unless (and p (file-exists? p) (memq 'execute (file-or-directory-permissions p)))
    (if git
        (acquisition-failure 'no-git 2 "git was not found: ~a" git)
        (acquisition-failure
         'no-git 2 "git was not found on PATH; install git to fetch the pinned game sources")))
  p)

;; git's environment: never prompt for credentials (a wrong URL fails
;; instead of waiting), never fetch missing objects lazily, allow only the
;; https and local (file) transports, and ignore the caller's repository
;; variables, so that `-C DIR` alone selects the checkout. CEILING (the
;; checkout's parent) stops repository discovery from climbing out of the
;; checkout into an enclosing repository. Configuration passed through the
;; environment (GIT_CONFIG_PARAMETERS, GIT_CONFIG_COUNT/KEY/VALUE) is kept:
;; proxies hand git their authentication that way (ADR-0069), and the
;; command-line `-c` settings below take precedence over it.
(define (git-environment ceiling)
  (define env (environment-variables-copy (current-environment-variables)))
  (for ([name (in-list '(#"GIT_DIR" #"GIT_WORK_TREE" #"GIT_INDEX_FILE" #"GIT_OBJECT_DIRECTORY"
                         #"GIT_ALTERNATE_OBJECT_DIRECTORIES" #"GIT_COMMON_DIR"
                         #"GIT_NAMESPACE" #"GIT_ASKPASS" #"SSH_ASKPASS"))])
    (environment-variables-set! env name #f))
  (environment-variables-set! env #"GIT_TERMINAL_PROMPT" #"0")
  (environment-variables-set! env #"GCM_INTERACTIVE" #"never")
  (environment-variables-set! env #"GIT_NO_LAZY_FETCH" #"1")
  (environment-variables-set! env #"GIT_ALLOW_PROTOCOL" #"https:file")
  (when ceiling
    (environment-variables-set! env #"GIT_CEILING_DIRECTORIES" (path->bytes ceiling)))
  env)

;; Configuration given on every git command line: the pinned files are
;; verified byte for byte, so no line-ending conversion from the user's
;; configuration (core.autocrlf, core.eol) may apply; no credential prompts.
(define git-overrides
  '("-c" "core.autocrlf=false" "-c" "core.eol=lf" "-c" "credential.interactive=never"))

;; Runs git with explicit arguments (no shell). Returns the exit status, the
;; trimmed standard output and the standard error.
(define (run-git git ceiling . args)
  (define out (open-output-bytes))
  (define err (open-output-bytes))
  (define status
    (parameterize ([current-output-port out] [current-error-port err]
                   [current-input-port (open-input-bytes #"")]
                   [current-environment-variables (git-environment ceiling)])
      (apply system*/exit-code git (append git-overrides args))))
  (values status
          (string-trim (bytes->string/utf-8 (get-output-bytes out) #\?))
          (bytes->string/utf-8 (get-output-bytes err) #\?)))

;; The tail of git's standard error on one line: its last two `fatal:` or
;; `error:` lines (the cause, not git's generic advice), else its last two.
(define (stderr-tail s)
  (define lines (filter (lambda (l) (not (string=? l "")))
                        (map string-trim (string-split s "\n"))))
  (define errors (filter (lambda (l) (regexp-match? #rx"^(fatal|error):" l)) lines))
  (define chosen (if (null? errors) lines errors))
  (define t (string-join (if (> (length chosen) 2) (take-right chosen 2) chosen) " | "))
  (cond
    [(string=? t "") "git gave no message"]
    [(> (string-length t) 300) (string-append "..." (substring t (- (string-length t) 300)))]
    [else t]))

;; Acquires the pinned checkout at DEST and verifies its game directory.
;; Raises exn:fail:game-sources for an acquisition failure, before changing
;; anything it refuses; returns a game-sources-fetch otherwise.
(define (fetch-game-sources #:url url
                            #:commit commit
                            #:dest [dest default-mdlzork-checkout]
                            #:game-subdir [subdir default-game-subdirectory]
                            #:files [files (default-game-source-files)]
                            #:extra-files [extra (default-game-extra-files)]
                            #:update? [update? #f]
                            #:git [git-exe #f]
                            #:log [log (current-output-port)])
  ;; A full object name only: never an option, a ref name or an abbreviation.
  (unless (and (string? commit) (regexp-match? #px"^[0-9a-f]{40}$" commit))
    (acquisition-failure 'bad-commit 1 "the pinned commit must be 40 lowercase hexadecimal digits: ~s"
                         commit))
  (define git (locate-git git-exe))
  ;; One physical path for every check, every git command and the verifier:
  ;; the parent with all symbolic links resolved (created if missing), plus
  ;; the checkout's own name, which must not itself be a link.
  (define-values (lexical-parent name _dir?) (split-path (path->complete-path dest)))
  (unless (and (path? lexical-parent) (path? name))
    (acquisition-failure 'not-repo 1 "~a does not name a checkout directory" dest))
  (make-parents! lexical-parent)
  (define parent (normalize-path lexical-parent))
  (define checkout (build-path parent name))
  (define dir (path->string checkout))
  (define (git-in . args) (apply run-git git parent "-C" dir args))
  (define cloned?
    (cond
      [(link-exists? checkout)
       (acquisition-failure
        'not-repo 1 "~a is a symbolic link, not a checkout directory; replace it with the checkout" dir)]
      [(or (directory-exists? checkout) (file-exists? checkout)) #f]
      [else
       (fprintf log "Cloning mdlzork from ~a into ~a ...\n" url dir)
       (flush-output log)
       (define-values (status _out err)
         (run-git git parent "clone" "--quiet" "--no-checkout"
                  "--config" "core.autocrlf=false" "--config" "core.eol=lf"
                  "--" url dir))
       (unless (zero? status)
         (acquisition-failure
          'clone 1 "cannot clone ~a into ~a (check the network connection and the URL): ~a"
          url dir (stderr-tail err)))
       #t]))
  (define (not-a-repository)
    (acquisition-failure
     'not-repo 1 "~a exists but is not a git repository; move it aside and fetch again" dir))
  (unless (directory-exists? (build-path checkout ".git")) (not-a-repository))
  ;; git must find exactly this checkout, never an enclosing repository.
  (let-values ([(status out _err) (git-in "rev-parse" "--show-toplevel" "--absolute-git-dir")])
    (unless (and (zero? status)
                 (equal? (string-split out "\n")
                         (list dir (path->string (build-path checkout ".git")))))
      (not-a-repository)))
  ;; The configured URL, not one rewritten by the user's url.*.insteadOf.
  (define-values (url-status actual-url _url-err) (git-in "config" "--get" "remote.origin.url"))
  (unless (zero? url-status)
    (acquisition-failure 'remote 1 "~a has no origin remote; move it aside and fetch again" dir))
  (unless (equal? actual-url url)
    (acquisition-failure
     'remote 1 "remote URL mismatch in ~a: origin is ~a, sources.lock.json pins ~a; refusing to use it"
     dir actual-url url))
  ;; A freshly cloned --no-checkout tree appears dirty (tracked files absent)
  ;; until checkout; that is not a user modification. Any other checkout must
  ;; be clean before anything is fetched into it.
  (unless cloned?
    (unless (file-exists? (build-path checkout ".git" "index"))
      (acquisition-failure
       'interrupted 1
       "~a has no checked-out files: an earlier fetch was interrupted; remove ~a and fetch again"
       dir dir))
    (let-values ([(status changes err) (git-in "--no-optional-locks" "status" "--porcelain")])
      (unless (zero? status)
        (acquisition-failure 'git 1 "cannot read the status of ~a: ~a" dir (stderr-tail err)))
      (unless (string=? changes "")
        (define n (length (string-split changes "\n")))
        (acquisition-failure
         'modified 1
         (string-append "refusing to touch the locally modified checkout ~a (~a changed path~a); "
                        "restore it with git, or remove it and fetch again")
         dir n (if (= n 1) "" "s")))))
  (when update?
    (fprintf log "Fetching ~a from ~a ...\n" (short-commit commit) url)
    (flush-output log)
    (define-values (status _out err) (git-in "fetch" "--quiet" "origin" commit))
    (unless (zero? status)
      (acquisition-failure
       'fetch 1 "cannot fetch ~a from ~a (check the network connection and the URL): ~a"
       (short-commit commit) url (stderr-tail err))))
  (define-values (type-status type _type-err) (git-in "cat-file" "-t" commit))
  (unless (and (zero? type-status) (equal? type "commit"))
    (if update?
        (acquisition-failure 'missing-commit 1 "missing pinned commit ~a in ~a after fetching from ~a"
                             commit dir url)
        (acquisition-failure 'missing-commit 1
                             "missing pinned commit ~a in ~a; run again with --update to fetch it"
                             commit dir)))
  ;; A clean checkout with HEAD detached at the pin is left untouched.
  (define unchanged?
    (and (not cloned?)
         (let-values ([(status head _err) (git-in "rev-parse" "--verify" "--quiet" "HEAD")])
           (and (zero? status) (equal? head commit)))
         (let-values ([(status _ref _err) (git-in "symbolic-ref" "--quiet" "HEAD")])
           (not (zero? status)))))
  (unless unchanged?
    (define-values (status _out err)
      (git-in "-c" "advice.detachedHead=false" "checkout" "--quiet" "--detach" commit))
    (unless (zero? status)
      (acquisition-failure 'checkout 1 "cannot check out ~a in ~a: ~a" commit dir (stderr-tail err)))
    (define-values (head-status head _err) (git-in "rev-parse" "HEAD"))
    (unless (and (zero? head-status) (equal? head commit))
      (acquisition-failure 'checkout 1 "commit mismatch in ~a: HEAD is ~a, not the pinned ~a"
                           dir head commit)))
  (when unchanged?
    (fprintf log "mdlzork checkout already at the pinned commit ~a; nothing fetched\n"
             (short-commit commit)))
  (define root (build-path checkout subdir))
  (game-sources-fetch (cond [cloned? 'cloned] [unchanged? 'unchanged] [else 'checked-out])
                      root
                      (game-sources-problems root #:files files #:extra-files extra)))

;; The `fetch` command's report: progress on stdout, one line per problem on
;; stderr. Returns the exit status (0, 1, or 2 when git is missing).
(define (fetch-game-sources/report #:url url
                                   #:commit commit
                                   #:dest [dest default-mdlzork-checkout]
                                   #:game-subdir [subdir default-game-subdirectory]
                                   #:files [files (default-game-source-files)]
                                   #:extra-files [extra (default-game-extra-files)]
                                   #:update? [update? #f]
                                   #:git [git #f])
  (with-handlers ([exn:fail:game-sources?
                   (lambda (e)
                     (eprintf "fetch-sources: ~a\n" (exn-message e))
                     (exn:fail:game-sources-status e))]
                  [exn:fail? (lambda (e)
                               (eprintf "fetch-sources: ~a\n"
                                        (string-replace (exn-message e) "\n" " "))
                               1)])
    (define r (fetch-game-sources #:url url #:commit commit #:dest dest #:game-subdir subdir
                                  #:files files #:extra-files extra #:update? update? #:git git))
    (define problems (game-sources-fetch-problems r))
    (cond
      [(null? problems)
       (printf "Verified ~a pinned game files (mdlzork ~a) in ~a\n"
               (+ (length files) (length extra)) (short-commit commit)
               (show (game-sources-fetch-root r)))
       0]
      [else
       (for ([p (in-list problems)]) (eprintf "fetch-sources: ~a\n" p))
       (eprintf (string-append "fetch-sources: ~a problem~a in the pinned game files; the checkout "
                               "is not repaired. Restore it with git, or remove ~a and fetch again.\n")
                (length problems) (if (= 1 (length problems)) "" "s") (show dest))
       1])))

;; ------------------------------------------------------------ commands

(define (verify-command argv)
  (define root default-game-source-root)
  (define default-root? #t)
  (define parsed?
    (with-handlers ([exn:fail? (lambda (e) (eprintf "~a\n" (exn-message e)) #f)])
      (command-line
       #:program "verify-sources"
       #:argv argv
       #:once-each
       [("--source-root") dir "Game directory to verify (default: the fetched pinned directory)"
                          (when (equal? dir "") (error 'verify-sources "--source-root is empty"))
                          (set! default-root? #f)
                          (set! root (path->complete-path dir))])
      #t))
  (cond
    [(not parsed?) 2]
    [else
     (define lock-problems (game-sources-lock-problems))
     (define file-problems (game-sources-problems root))
     (define problems (append lock-problems file-problems))
     (cond
       [(null? problems)
        (printf "Verified ~a pinned game files (mdlzork ~a) in ~a\n"
                (+ (length (default-game-source-files)) (length (default-game-extra-files)))
                (substring pinned-game-commit 0 12)
                (show root))
        0]
       [else
        (for ([p (in-list problems)]) (eprintf "verify-sources: ~a\n" p))
        (eprintf "verify-sources: ~a problem~a.\n" (length problems)
                 (if (= 1 (length problems)) "" "s"))
        (when (and default-root? (pair? file-problems))
          (eprintf (string-append
                    "verify-sources: missing sources: run `racket -l zork/sources -- fetch` "
                    "(or `make sources`). Changed files: neither overwrites a modified checkout; "
                    "restore it with git, or remove .cache/upstream/mdlzork and fetch again.\n")))
        1])]))

(define (fetch-command argv)
  (define update? #f)
  (define parsed?
    (with-handlers ([exn:fail? (lambda (e) (eprintf "~a\n" (exn-message e)) #f)])
      (command-line
       #:program "fetch-sources"
       #:argv argv
       #:once-each
       [("--update") "Fetch the pinned commit from the remote when the checkout lacks it"
                     (set! update? #t)])
      #t))
  (cond
    [(not parsed?) 2]
    [else
     (define lock-problems (game-sources-lock-problems))
     (cond
       [(pair? lock-problems)
        (for ([p (in-list lock-problems)]) (eprintf "fetch-sources: ~a\n" p))
        1]
       [else
        (define lock
          (with-handlers ([exn:fail? values])
            (call-with-values mdlzork-lock-source cons)))
        (cond
          [(exn? lock)
           (eprintf "fetch-sources: sources.lock.json: ~a\n" (exn-message lock))
           1]
          [else (fetch-game-sources/report #:url (car lock) #:commit (cdr lock)
                                           #:update? update?)])])]))

;; `fetch ...` acquires; anything else is the verifier's command line.
(define (sources-command argv)
  (define args (vector->list argv))
  (if (and (pair? args) (equal? (car args) "fetch"))
      (fetch-command (list->vector (cdr args)))
      (verify-command argv)))

(module+ main
  (exit (sources-command (current-command-line-arguments))))
