#lang racket/base
;; Player source acquisition in Racket (#214 A1.2, A1.6; ADR-0069):
;; `racket -l zork/sources -- fetch [--update]` clones only the mdlzork pin,
;; with the immutability checks of scripts/fetch_sources.py, then runs the
;; SHA-256 verification of zork/sources.rkt.
;;
;; No network: every case uses a local fixture repository built with
;; `git init` in a temporary directory, passed to the fetcher through its
;; keyword arguments (#:url, #:commit, #:dest, ...). The cases that need git
;; are skipped, with a printed reason, when git is not on PATH; the no-git
;; diagnostics run everywhere. With MDL_FETCH_TRANSCRIPTS=1 each diagnostic
;; case prints what the command writes, for the evidence note.
(require racket/file racket/list racket/path racket/port racket/string racket/system rackunit
         racket/runtime-path compiler/find-exe
         (only-in file/sha1 bytes->hex-string)
         "../zork/sources.rkt")

(define-runtime-path sources-module "../zork/sources.rkt")
(define-runtime-path lock-file "../sources.lock.json")

(define git (find-executable-path "git"))
(define show-transcripts? (equal? (getenv "MDL_FETCH_TRANSCRIPTS") "1"))
(define skipped 0)

;; A case that needs git: skipped visibly when git is missing.
(define-syntax-rule (git-test-case name body ...)
  (if git
      (test-case name body ...)
      (begin (set! skipped (add1 skipped))
             (printf "SKIP (git not found on PATH): ~a\n" name))))

(define (sha256-hex bs) (bytes->hex-string (sha256-bytes bs)))

;; Fixture contents: a game subdirectory with one game file and one HELP file.
(define a #"<DEFINE A () 1>\r\n")
(define h #"help text\r\n")
(define subdir "game")
(define spec-files (list (list "A.mud" (sha256-hex a))))
(define spec-extra (list (list "MDL/MADADV.HELP" (sha256-hex h))))

;; An isolated git environment: no system or user configuration (signing,
;; hooks, templates), none of the caller's repository or configuration
;; variables, fixed identities, no prompts.
(define (isolated-env home)
  (define env (environment-variables-copy (current-environment-variables)))
  (for ([name (in-list (environment-variables-names env))]
        #:when (or (member name '(#"GIT_DIR" #"GIT_WORK_TREE" #"GIT_INDEX_FILE"
                                  #"GIT_OBJECT_DIRECTORY" #"GIT_ALTERNATE_OBJECT_DIRECTORIES"
                                  #"GIT_COMMON_DIR" #"GIT_NAMESPACE" #"GIT_CONFIG_GLOBAL"
                                  #"GIT_CONFIG_SYSTEM" #"GIT_CONFIG_PARAMETERS"
                                  #"GIT_CONFIG_COUNT" #"GIT_CEILING_DIRECTORIES"))
                   (regexp-match? #rx#"^GIT_CONFIG_(KEY|VALUE)_" name)))
    (environment-variables-set! env name #f))
  (for ([kv (list (cons "HOME" (path->string home))
                  (cons "GIT_CONFIG_NOSYSTEM" "1")
                  (cons "GIT_AUTHOR_NAME" "fixture") (cons "GIT_AUTHOR_EMAIL" "fixture@invalid")
                  (cons "GIT_COMMITTER_NAME" "fixture")
                  (cons "GIT_COMMITTER_EMAIL" "fixture@invalid"))])
    (environment-variables-set! env (string->bytes/utf-8 (car kv)) (string->bytes/utf-8 (cdr kv))))
  (environment-variables-set! env #"XDG_CONFIG_HOME" #f)
  env)

;; Run git in DIR for the fixture; fail the test on a non-zero exit.
(define (git! dir . args)
  (define out (open-output-string))
  (define err (open-output-string))
  (define status
    (parameterize ([current-output-port out] [current-error-port err]
                   [current-input-port (open-input-string "")])
      (apply system*/exit-code git "-C" (path->string dir) args)))
  (unless (zero? status)
    (error 'fixture "git ~a failed (~a): ~a" args status (get-output-string err)))
  (string-trim (get-output-string out)))

(define (write-file! p bs)
  (make-directory* (let-values ([(base _n _d) (split-path p)]) base))
  (call-with-output-file p (lambda (o) (write-bytes bs o)) #:exists 'truncate))

;; Builds T/origin (one commit with the game files) and calls PROC with the
;; temp dir, the origin URL, the first commit and the destination checkout
;; (T/cache/upstream/mdlzork, whose parent does not exist yet).
(define (with-fixture proc)
  ;; physical (links resolved), as the fetcher reports its paths
  (define tmp (normalize-path (make-temporary-file "game-sources-fetch-~a" 'directory
                                                   (find-system-path 'temp-dir))))
  (dynamic-wind
   void
   (lambda ()
     (parameterize ([current-environment-variables (isolated-env tmp)])
       (define origin (build-path tmp "origin"))
       (make-directory origin)
       (git! origin "init" "-q")
       (git! origin "symbolic-ref" "HEAD" "refs/heads/main")
       (write-file! (build-path origin subdir "A.mud") a)
       (write-file! (build-path origin subdir "MDL" "MADADV.HELP") h)
       (git! origin "add" "-A")
       (git! origin "commit" "-q" "-m" "pinned")
       (proc tmp (path->string origin) (git! origin "rev-parse" "HEAD")
             (build-path tmp "cache" "upstream" "mdlzork"))))
   (lambda () (delete-directory/files tmp #:must-exist? #f))))

;; A second commit on the origin, not yet in the checkout.
(define (add-origin-commit! url)
  (define origin (string->path url))
  (write-file! (build-path origin "README") #"later\n")
  (git! origin "add" "-A")
  (git! origin "commit" "-q" "-m" "later")
  (git! origin "rev-parse" "HEAD"))

(define (fetch url commit dest #:update? [update? #f] #:files [files spec-files] #:git [g #f])
  (fetch-game-sources #:url url #:commit commit #:dest dest #:game-subdir subdir
                      #:files files #:extra-files spec-extra #:update? update?
                      #:git g #:log (open-output-nowhere)))

;; The command's report: exit status, stdout and stderr.
(define (report label url commit dest #:update? [update? #f] #:files [files spec-files])
  (define out (open-output-string))
  (define err (open-output-string))
  (define status
    (parameterize ([current-output-port out] [current-error-port err])
      (fetch-game-sources/report #:url url #:commit commit #:dest dest #:game-subdir subdir
                                 #:files files #:extra-files spec-extra #:update? update?)))
  (when show-transcripts?
    (printf "--- ~a: exit ~a\n~a~a" label status (get-output-string out) (get-output-string err)))
  (values status (get-output-string out) (get-output-string err)))

(define (fetch-error-kind thunk)
  (with-handlers ([exn:fail:game-sources? exn:fail:game-sources-kind]) (thunk) 'no-error))

(define (head dest) (git! dest "rev-parse" "HEAD"))
(define (git-succeeds? dir . args)
  (parameterize ([current-output-port (open-output-nowhere)]
                 [current-error-port (open-output-nowhere)]
                 [current-input-port (open-input-string "")])
    (zero? (apply system*/exit-code git "-C" (path->string dir) args))))
(define (reflog-length dest) (length (string-split (git! dest "reflog" "show" "HEAD") "\n")))

;; ---------------------------------------------------------------- cases

(git-test-case "a missing checkout is cloned, checked out at the pin and verified"
  (with-fixture
    (lambda (tmp url c1 dest)
      (define r (fetch url c1 dest))
      (check-equal? (game-sources-fetch-action r) 'cloned)
      (check-equal? (game-sources-fetch-problems r) '())
      (check-equal? (simplify-path (game-sources-fetch-root r)) (simplify-path (build-path dest subdir)))
      (check-equal? (head dest) c1)
      (check-equal? (git! dest "status" "--porcelain") "")
      (check-equal? (file->bytes (build-path dest subdir "A.mud")) a)
      ;; the command's report for a fresh clone
      (define dest2 (build-path tmp "cache2" "mdlzork"))
      (define-values (status out err) (report "clone then verify" url c1 dest2))
      (check-equal? status 0 err)
      (check-equal? err "")
      (check-regexp-match #rx"^Cloning mdlzork from " out)
      (check-regexp-match #rx"(?m:^Verified 2 pinned game files)" out)
      (check-equal? (head dest2) c1))))

(git-test-case "a repeat run is a no-op: no remote contact, no checkout change, still verifies"
  (with-fixture
    (lambda (tmp url c1 dest)
      (fetch url c1 dest)
      ;; The origin disappears: any fetch or clone would now fail.
      (rename-file-or-directory (string->path url) (build-path tmp "origin-gone"))
      (define file (build-path dest subdir "A.mud"))
      (define mtime (file-or-directory-modify-seconds file))
      (define reflog (reflog-length dest))
      (define r (fetch url c1 dest))
      (check-equal? (game-sources-fetch-action r) 'unchanged)
      (check-equal? (game-sources-fetch-problems r) '())
      (check-equal? (head dest) c1)
      (check-equal? (reflog-length dest) reflog "no checkout was recorded")
      (check-equal? (file-or-directory-modify-seconds file) mtime)
      (define-values (status out err) (report "repeat run" url c1 dest))
      (check-equal? status 0 err)
      (check-regexp-match #rx"already at the pinned commit" out))))

(git-test-case "a missing pinned commit is refused without --update and fetched with it"
  (with-fixture
    (lambda (tmp url c1 dest)
      (fetch url c1 dest)
      (define c2 (add-origin-commit! url))
      (check-equal? (fetch-error-kind (lambda () (fetch url c2 dest))) 'missing-commit)
      (check-equal? (head dest) c1 "nothing changed")
      (define-values (status out err) (report "missing commit" url c2 dest))
      (check-equal? status 1)
      (check-equal? out "")
      (check-regexp-match #rx"missing pinned commit .*--update" err)
      (check-equal? (length (string-split err "\n")) 1 "one-line diagnostic")
      (define r (fetch url c2 dest #:update? #t))
      (check-equal? (game-sources-fetch-action r) 'checked-out)
      (check-equal? (game-sources-fetch-problems r) '())
      (check-equal? (head dest) c2))))

(git-test-case "a modified checkout is refused and left unchanged"
  (with-fixture
    (lambda (tmp url c1 dest)
      (fetch url c1 dest)
      (define c2 (add-origin-commit! url))
      (fetch url c1 dest)
      (define file (build-path dest subdir "A.mud"))
      (write-file! file #"<DEFINE A () 99>\r\n")
      (check-equal? (fetch-error-kind (lambda () (fetch url c2 dest #:update? #t))) 'modified)
      ;; refused before --update fetched anything into it
      (check-false (git-succeeds? dest "cat-file" "-t" c2) "nothing was fetched")
      (check-equal? (file->bytes file) #"<DEFINE A () 99>\r\n")
      (check-equal? (head dest) c1)
      (define-values (status out err) (report "modified checkout" url c1 dest))
      (check-equal? status 1)
      (check-regexp-match #rx"locally modified" err)
      (check-equal? (length (string-split err "\n")) 1)
      ;; an untracked file counts as a modification too
      (git! dest "checkout" "--" ".")
      (write-file! (build-path dest subdir "EXTRA.mud") #"x")
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 dest))) 'modified)
      (check-true (file-exists? (build-path dest subdir "EXTRA.mud"))))))

(git-test-case "a checkout whose remote differs from the lock is refused"
  (with-fixture
    (lambda (tmp url c1 dest)
      (fetch url c1 dest)
      (git! dest "remote" "set-url" "origin" "https://example.invalid/other.git")
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 dest))) 'remote)
      (define-values (status out err) (report "wrong remote" url c1 dest))
      (check-equal? status 1)
      (check-regexp-match #rx"remote URL .*example\\.invalid/other\\.git" err)
      (check-equal? (length (string-split err "\n")) 1))))

(git-test-case "a destination that is not a git repository is refused and left alone"
  (with-fixture
    (lambda (tmp url c1 dest)
      (write-file! (build-path dest "notes.txt") #"mine")
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 dest))) 'not-repo)
      (check-equal? (directory-list dest) (list (string->path "notes.txt")))
      (define-values (status out err) (report "not a git repository" url c1 dest))
      (check-equal? status 1)
      (check-regexp-match #rx"not a git repository" err)
      ;; a plain file in place of the checkout directory
      (define file-dest (build-path tmp "file-dest"))
      (write-file! file-dest #"x")
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 file-dest))) 'not-repo))))

(git-test-case "a clone failure names the network or URL and includes git's message"
  (with-fixture
    (lambda (tmp url c1 dest)
      (define bad (path->string (build-path tmp "no-such-repository")))
      (check-equal? (fetch-error-kind (lambda () (fetch bad c1 dest))) 'clone)
      (check-false (directory-exists? dest))
      (define-values (status out err) (report "clone failure" bad c1 dest))
      (check-equal? status 1)
      (check-regexp-match #rx"cannot clone .*network.*URL.*no-such-repository" err)
      (check-equal? (length (string-split err "\n")) 1))))

(git-test-case "a fetch failure with --update names the network or URL and includes git's message"
  (with-fixture
    (lambda (tmp url c1 dest)
      (fetch url c1 dest)
      (define c2 (add-origin-commit! url))
      (rename-file-or-directory (string->path url) (build-path tmp "origin-gone"))
      (check-equal? (fetch-error-kind (lambda () (fetch url c2 dest #:update? #t))) 'fetch)
      (define-values (status out err) (report "fetch failure" url c2 dest #:update? #t))
      (check-equal? status 1)
      (check-regexp-match #rx"cannot fetch .*network.*URL.*: .+" err)
      (check-equal? (length (string-split err "\n")) 1)
      (check-equal? (head dest) c1))))

(git-test-case "a hash mismatch after checkout is reported by the verifier, exit 1"
  (with-fixture
    (lambda (tmp url c1 dest)
      (define wrong (list (list "A.mud" (make-string 64 #\0))))
      (define r (fetch url c1 dest #:files wrong))
      (check-equal? (length (game-sources-fetch-problems r)) 1)
      (check-regexp-match #rx"A\\.mud: hash mismatch" (car (game-sources-fetch-problems r)))
      (define-values (status out err) (report "hash mismatch" url c1 dest #:files wrong))
      (check-equal? status 1)
      (check-regexp-match #rx"A\\.mud: hash mismatch" err))))

(git-test-case "GIT_DIR and GIT_WORK_TREE in the caller's environment do not redirect git"
  (with-fixture
    (lambda (tmp url c1 dest)
      (fetch url c1 dest)
      (define env (environment-variables-copy (current-environment-variables)))
      (environment-variables-set! env #"GIT_DIR" (path->bytes (build-path url ".git")))
      (environment-variables-set! env #"GIT_WORK_TREE" (string->bytes/utf-8 url))
      (parameterize ([current-environment-variables env])
        (check-equal? (game-sources-fetch-action (fetch url c1 dest)) 'unchanged)))))

;; S1 of the #227 review: the pinned files are verified byte for byte, so
;; the user's line-ending conversion must not apply to the checkout.
(git-test-case "core.autocrlf=true in the user's configuration does not change checked-out bytes"
  (with-fixture
    (lambda (tmp url c1 dest)
      (define origin (string->path url))
      ;; a checkout made earlier without any repository setting, at c1
      (define old (build-path tmp "old"))
      (git! tmp "clone" "-q" url (path->string old))
      (define lf #"lf only\n")
      (write-file! (build-path origin subdir "LF.mud") lf)
      (git! origin "add" "-A")
      (git! origin "commit" "-q" "-m" "an LF file")
      (define c2 (git! origin "rev-parse" "HEAD"))
      (define files (append spec-files (list (list "LF.mud" (sha256-hex lf)))))
      ;; now the user turns autocrlf on
      (write-file! (build-path tmp ".gitconfig") #"[core]\n\tautocrlf = true\n")
      (define r (fetch url c2 dest #:files files))
      (check-equal? (game-sources-fetch-problems r) '() "fresh clone")
      (check-equal? (file->bytes (build-path dest subdir "LF.mud")) lf)
      (define r2 (fetch url c2 old #:files files #:update? #t))
      (check-equal? (game-sources-fetch-action r2) 'checked-out)
      (check-equal? (game-sources-fetch-problems r2) '() "existing checkout")
      (check-equal? (file->bytes (build-path old subdir "LF.mud")) lf)
      (check-equal? (game-sources-fetch-action (fetch url c2 old #:files files)) 'unchanged))))

;; S2: an empty .git must not let git discovery reach an enclosing repository.
(git-test-case "an empty .git directory is refused; the enclosing repository is not touched"
  (with-fixture
    (lambda (tmp url c1 dest)
      (define parent (build-path tmp "parent"))
      (make-directory parent)
      (git! parent "init" "-q")
      (git! parent "symbolic-ref" "HEAD" "refs/heads/main")
      (write-file! (build-path parent "x") #"x")
      (git! parent "add" "-A")
      (git! parent "commit" "-q" "-m" "parent")
      (git! parent "remote" "add" "origin" url)
      (define before (git! parent "rev-parse" "HEAD"))
      (define sub (build-path parent "sub"))
      (make-directory* (build-path sub ".git"))
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 sub #:update? #t))) 'not-repo)
      (check-equal? (git! parent "rev-parse" "HEAD") before)
      (check-equal? (git! parent "symbolic-ref" "HEAD") "refs/heads/main")
      (check-false (git-succeeds? parent "cat-file" "-t" c1) "nothing fetched into the parent"))))

;; S3: one physical path for the checks, git and the verifier.
(git-test-case "a destination written through a symbolic link and .. is used physically"
  (with-fixture
    (lambda (tmp url c1 dest)
      (make-directory* (build-path tmp "deep" "inner"))
      (make-file-or-directory-link (build-path tmp "deep" "inner") (build-path tmp "L"))
      (define d (build-path tmp "L" 'up "mdlzork"))
      (define r (fetch url c1 d))
      (check-equal? (game-sources-fetch-action r) 'cloned)
      (check-equal? (game-sources-fetch-problems r) '())
      (check-equal? (game-sources-fetch-root r) (build-path tmp "deep" "mdlzork" subdir))
      (check-equal? (head (build-path tmp "deep" "mdlzork")) c1)
      (check-false (directory-exists? (build-path tmp "mdlzork")) "not the lexical path")
      (check-equal? (game-sources-fetch-action (fetch url c1 d)) 'unchanged))))

;; N8: what is not a plain checkout directory is refused.
(git-test-case "a .git file, a dangling or a live symbolic link as the destination is refused"
  (with-fixture
    (lambda (tmp url c1 dest)
      (define with-git-file (build-path tmp "gitfile"))
      (write-file! (build-path with-git-file ".git") #"gitdir: /nonexistent\n")
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 with-git-file))) 'not-repo)
      (define dangling (build-path tmp "dangling"))
      (make-file-or-directory-link (build-path tmp "nowhere") dangling)
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 dangling))) 'not-repo)
      (check-false (directory-exists? (build-path tmp "nowhere")) "the link was not followed")
      (fetch url c1 dest)
      (define live (build-path tmp "live"))
      (make-file-or-directory-link dest live)
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 live))) 'not-repo))))

;; N3: the no-op path requires a detached HEAD at the pin.
(git-test-case "a clean checkout on a branch at the pin is detached, not left as is"
  (with-fixture
    (lambda (tmp url c1 dest)
      (git! tmp "clone" "-q" url (path->string dest))
      (check-equal? (game-sources-fetch-action (fetch url c1 dest)) 'checked-out)
      (check-false (git-succeeds? dest "symbolic-ref" "-q" "HEAD") "detached")
      (check-equal? (head dest) c1))))

;; N4: an interrupted --no-checkout clone has no index.
(git-test-case "an interrupted clone (no index) is refused with a specific hint"
  (with-fixture
    (lambda (tmp url c1 dest)
      (git! tmp "clone" "-q" "--no-checkout" url (path->string dest))
      (check-equal? (fetch-error-kind (lambda () (fetch url c1 dest))) 'interrupted)
      (define-values (status out err) (report "interrupted clone" url c1 dest))
      (check-equal? status 1)
      (check-regexp-match #rx"an earlier fetch was interrupted; remove .* and fetch again" err)
      (check-equal? (length (string-split err "\n")) 1))))

;; N1: the configured URL is compared, not one rewritten by insteadOf.
(git-test-case "a user's url.insteadOf rewrite is not a remote mismatch"
  (with-fixture
    (lambda (tmp url c1 dest)
      (fetch url c1 dest)
      (write-file! (build-path tmp ".gitconfig")
                   (string->bytes/utf-8
                    (format "[url \"https://example.invalid/mirror.git\"]\n\tinsteadOf = ~a\n" url)))
      (check-equal? (game-sources-fetch-action (fetch url c1 dest)) 'unchanged))))

;; Configuration passed in the environment reaches git (proxies pass their
;; authentication that way): here a url.insteadOf in GIT_CONFIG_PARAMETERS
;; serves the https URL from the local fixture.
(git-test-case "configuration in GIT_CONFIG_PARAMETERS is kept for git"
  (with-fixture
    (lambda (tmp url c1 dest)
      (define https-url "https://mirror.invalid/mdlzork.git")
      (define env (environment-variables-copy (current-environment-variables)))
      (environment-variables-set!
       env #"GIT_CONFIG_PARAMETERS"
       (string->bytes/utf-8 (format "'url.~a.insteadof=~a'" url https-url)))
      (parameterize ([current-environment-variables env])
        (define r (fetch https-url c1 dest))
        (check-equal? (game-sources-fetch-action r) 'cloned)
        (check-equal? (game-sources-fetch-problems r) '()))
      (check-equal? (git! dest "config" "--get" "remote.origin.url") https-url))))

;; N2: only https and local (file) transports.
(git-test-case "a transport other than https or file is refused by git, without connecting"
  (with-fixture
    (lambda (tmp url c1 dest)
      (define-values (status out err) (report "ssh transport" "ssh://example.invalid/x.git" c1 dest))
      (check-equal? status 1)
      (check-regexp-match #rx"cannot clone .*transport 'ssh' not allowed" err))))

;; ------------------------------------------------- no git (runs everywhere)

(define some-commit (make-string 40 #\a))

(test-case "a commit that is not 40 hexadecimal digits is refused before git runs"
  (for ([bad (list "0" "--upload-pack=x" (make-string 40 #\g) (string-upcase some-commit))])
    (check-equal? (fetch-error-kind (lambda () (fetch "https://example.invalid/x.git" bad
                                                      "/nonexistent/dest" #:git "/nonexistent/git")))
                  'bad-commit bad)))

(test-case "git missing from PATH: a usage-class failure (2) before anything is created"
  (define tmp (make-temporary-file "game-sources-nogit-~a" 'directory (find-system-path 'temp-dir)))
  (dynamic-wind
   void
   (lambda ()
     (define env (environment-variables-copy (current-environment-variables)))
     (environment-variables-set! env #"PATH" (path->bytes tmp))
     (define dest (build-path tmp "cache" "mdlzork"))
     (parameterize ([current-environment-variables env])
       (check-equal? (fetch-error-kind (lambda () (fetch "https://example.invalid/x.git" some-commit dest)))
                     'no-git)
       (define-values (status out err) (report "git missing" "https://example.invalid/x.git" some-commit dest))
       (check-equal? status 2)
       (check-regexp-match #rx"git was not found on PATH" err)
       (check-equal? (length (string-split err "\n")) 1))
     (check-false (directory-exists? (build-path tmp "cache")))
     ;; an injected git executable that does not exist is the same failure
     (check-equal? (fetch-error-kind
                    (lambda () (fetch "https://example.invalid/x.git" some-commit dest
                                      #:git (build-path tmp "no-git"))))
                   'no-git))
   (lambda () (delete-directory/files tmp #:must-exist? #f))))

;; The command line, in a separate process.
(define (run-cli #:env [env (current-environment-variables)] . args)
  (define out (open-output-string))
  (define err (open-output-string))
  (define status
    (parameterize ([current-output-port out] [current-error-port err]
                   [current-input-port (open-input-string "")]
                   [current-environment-variables env])
      (apply system*/exit-code (find-exe) (path->string sources-module) args)))
  (values status (get-output-string out) (get-output-string err)))

(test-case "CLI: fetch without git on PATH exits 2 with a one-line message"
  (define tmp (make-temporary-file "game-sources-nogit-~a" 'directory (find-system-path 'temp-dir)))
  (dynamic-wind
   void
   (lambda ()
     (define env (environment-variables-copy (current-environment-variables)))
     (environment-variables-set! env #"PATH" (path->bytes tmp))
     (define-values (status out err) (run-cli #:env env "fetch"))
     (when show-transcripts? (printf "--- CLI fetch, git missing: exit ~a\n~a~a" status out err))
     (check-equal? status 2)
     (check-equal? out "")
     (check-regexp-match #rx"^fetch-sources: git was not found on PATH" err)
     (check-equal? (length (string-split err "\n")) 1))
   (lambda () (delete-directory/files tmp #:must-exist? #f))))

(test-case "CLI: fetch usage errors exit 2"
  (for ([args (list '("fetch" "--bogus") '("fetch" "--source-root" "x") '("fetch" "extra")
                    '("--source-root" "x" "fetch"))])
    (define-values (status _out err) (apply run-cli args))
    (check-equal? status 2 (format "~s: ~a" args err))))

(test-case "the default checkout holds the verifier's default game directory"
  (check-equal? (simplify-path (build-path default-mdlzork-checkout default-game-subdirectory))
                (simplify-path default-game-source-root)))

(test-case "the fetcher's URL and commit are the mdlzork entry of sources.lock.json"
  (define-values (url commit) (mdlzork-lock-source))
  (define text (file->string lock-file))
  (check-equal? url "https://github.com/heasm66/mdlzork.git")
  (check-regexp-match (regexp-quote url) text)
  (check-regexp-match (regexp-quote commit) text)
  (check-equal? (string-length commit) 40))

;; `make test-historical` runs this after `make sources`: on the fetched
;; checkout, `fetch` is a no-op that verifies (no network, no checkout).
(when (equal? (getenv "MDL_PINNED_SOURCES") "1")
  (git-test-case "CLI: fetch on the fetched pinned checkout is a no-op that verifies, exit 0"
    ;; Preconditions first, so that this case can never run a checkout in
    ;; the shared .cache: clean, detached at the pin.
    (define-values (_url pin) (mdlzork-lock-source))
    (define co default-mdlzork-checkout)
    (check-equal? (git! co "rev-parse" "HEAD") pin "the fetched checkout is at the pin")
    (check-equal? (git! co "--no-optional-locks" "status" "--porcelain") "" "and clean")
    (check-false (git-succeeds? co "symbolic-ref" "-q" "HEAD") "and detached")
    (define-values (status out err)
      (if (and (equal? (git! co "rev-parse" "HEAD") pin)
               (equal? (git! co "--no-optional-locks" "status" "--porcelain") "")
               (not (git-succeeds? co "symbolic-ref" "-q" "HEAD")))
          (run-cli "fetch")
          (values 'not-run "" "preconditions failed; fetch not run")))
    (check-equal? status 0 err)
    (check-regexp-match #rx"^mdlzork checkout already at the pinned commit bdcd4a671b47; nothing fetched\n" out)
    (check-regexp-match #rx"(?m:^Verified 15 pinned game files)" out)))

(when (positive? skipped)
  (printf "game_sources_fetch_test: ~a git-dependent case~a SKIPPED (git not found on PATH)\n"
          skipped (if (= skipped 1) "" "s")))
