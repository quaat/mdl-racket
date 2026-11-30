#lang racket/base
;; #214 (#234, #235): every command-line launch mode refuses game files that
;; differ from the pinned ones, before printing anything, with exit 1.
;;
;; The launcher finds the game through runtime paths relative to its own
;; code (zork/../.cache/upstream/...), and nothing under the real
;; .cache/upstream may be changed. So this test builds a throwaway tree in
;; $TMPDIR: a copy of zork/, mdl/ and sources.lock.json next to a copy of the
;; pinned game directory with one file edited, compiles it once, and runs the
;; copied zork/cli.rkt in fresh processes:
;;   plain, --game-save-dir, --save-dir --save-slot (host checkpoint record)
;;   and --save-dir --resume (host checkpoint resume; #235).
;; A control run on an unedited tree shows the copied launcher plays.
;; Requires the pinned upstream source; run from make test-historical.
(require rackunit racket/runtime-path racket/file racket/port racket/string
         compiler/find-exe "../zork/main.rkt")

(define-runtime-path repo "..")
(unless (directory-exists? default-source-root)
  (error 'launcher-integrity-cli-test "pinned source missing: ~a (run `make sources`)"
         default-source-root))
(define racket-exe (find-exe))
(define game-rel (build-path ".cache" "upstream" "mdlzork" "mdlzork_771212" "patched_confusion"))

(define (make-tree dir edit?)
  (make-directory* dir)
  (for ([d '("zork" "mdl")])
    (copy-directory/files (build-path repo d) (build-path dir d)))
  (copy-file (build-path repo "sources.lock.json") (build-path dir "sources.lock.json"))
  (define game (build-path dir game-rel))
  (let-values ([(parent _name _dir?) (split-path game)]) (make-directory* parent))
  (copy-directory/files (simplify-path default-source-root #f) game)
  (when edit?
    (with-output-to-file (build-path game "77np.mud") #:exists 'append
      (lambda () (write-string ";"))))
  (define-values (status _out err)
    (run (list "-l-" "raco" "make" (path->string (build-path dir "zork" "cli.rkt"))) ""))
  (unless (zero? status) (error 'make-tree "raco make failed: ~a" err)))

(define (run args stdin-text)
  (define-values (proc out in err)
    (apply subprocess #f #f #f racket-exe args))
  (define out-text #f)
  (define err-text #f)
  (define readers (list (thread (lambda () (set! out-text (port->string out))))
                        (thread (lambda () (set! err-text (port->string err))))))
  (with-handlers ([exn:fail:filesystem? void])
    (write-string stdin-text in)
    (close-output-port in))
  (unless (sync/timeout 600 proc)
    (subprocess-kill proc #t)
    (fail (format "~s: no exit within 600 s" args)))
  (for-each thread-wait readers)
  (close-input-port out)
  (close-input-port err)
  (values (subprocess-status proc) out-text err-text))

(define (private-dir parent name)
  (define d (build-path parent name))
  (make-directory d)
  (file-or-directory-permissions d #o700)
  (path->string d))

(define work (make-temporary-file "zork-integrity-cli-~a" 'directory))
(dynamic-wind
 void
 (lambda ()
   (define edited (build-path work "edited"))
   (define pristine (build-path work "pristine"))
   (make-tree edited #t)
   (make-tree pristine #f)
   (define (cli tree . args)
     (run (list* (path->string (build-path tree "zork" "cli.rkt")) "--fixed-clock" "250776000"
                 "--no-notice" args)
          "quit\ny\n"))

   ;; A host checkpoint slot recorded on the unedited tree, to resume on the
   ;; edited one.
   (define slots (private-dir work "slots"))
   (let-values ([(status out err) (cli pristine "--save-dir" slots "--save-slot" "s1")])
     (check-equal? status 0 err)
     (check-true (file-exists? (build-path slots "s1.save")) err))
   ;; Control: the copied, unedited launcher plays.
   (let-values ([(status out err) (cli pristine)])
     (check-equal? status 0 err)
     (check-regexp-match #rx"Do you wish to leave the game\\?" out))

   (define saves (private-dir work "saves"))
   (define record-slots (private-dir work "record-slots"))
   (for ([mode (list (list "plain")
                     (list "--game-save-dir" saves)
                     (list "--save-dir" record-slots "--save-slot" "s2")
                     (list "--save-dir" slots "--resume" "s1"))])
     (define args (if (equal? mode '("plain")) '() mode))
     (define-values (status out err) (apply cli edited args))
     (check-equal? status 1 (format "~a: ~a" mode err))
     (check-equal? out "" (format "~a" mode))                 ; nothing printed
     (check-regexp-match #rx"^zork launcher: pinned game file hash mismatch: 77np.mud in " err)
     (check-regexp-match #rx"racket -l zork/sources" err))
   ;; Nothing written by the refused runs.
   (check-equal? (directory-list saves) '())
   (check-equal? (directory-list record-slots) '()))
 (lambda () (delete-directory/files work)))
