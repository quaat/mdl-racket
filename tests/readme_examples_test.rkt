#lang racket/base
;; The README's `#lang mdl` examples are executable documentation (#214,
;; README requirement "every executable example must be validated").
;;
;; Each ```mdl block that is immediately followed by a ```text block whose
;; first line is "$ racket <file>.mdl" is written to <file>.mdl in a fresh
;; temporary directory and run with this Racket executable, as a reader
;; would run it. The process must exit 0 and its standard output must equal
;; the rest of the text block exactly. Nothing is written to stderr.
(require racket/file racket/list racket/port racket/runtime-path racket/string
         racket/system rackunit)

(define-runtime-path readme "../README.md")

;; Returns a list of (lang . body) for every fenced block, in order.
(define (fenced-blocks text)
  (let loop ([lines (string-split text "\n" #:trim? #f)] [acc '()])
    (cond
      [(null? lines) (reverse acc)]
      [(regexp-match #px"^```([A-Za-z0-9_-]*)\\s*$" (car lines))
       => (lambda (m)
            (define-values (body rest)
              (splitf-at (cdr lines) (lambda (l) (not (regexp-match? #px"^```\\s*$" l)))))
            (when (null? rest)
              (error 'readme-examples "unterminated fenced block in README.md"))
            (loop (cdr rest) (cons (cons (cadr m) (string-join body "\n")) acc)))]
      [else (loop (cdr lines) acc)])))

(define (examples)
  (let loop ([blocks (fenced-blocks (file->string readme))] [acc '()])
    (cond
      [(or (null? blocks) (null? (cdr blocks))) (reverse acc)]
      [(and (equal? (car (car blocks)) "mdl")
            (equal? (car (cadr blocks)) "text")
            (regexp-match #px"^\\$ racket ([A-Za-z0-9_-]+\\.mdl)\n(.*)$" (cdr (cadr blocks))))
       => (lambda (m)
            (loop (cddr blocks)
                  (cons (list (cadr m) (cdr (car blocks)) (string-append (caddr m) "\n")) acc)))]
      [else (loop (cdr blocks) acc)])))

(define racket-exe (find-system-path 'exec-file))
(define racket-path
  (or (and (absolute-path? racket-exe) racket-exe)
      (find-executable-path racket-exe)
      (error 'readme-examples "cannot locate the racket executable")))

(define found (examples))
;; The README shows two programs; losing one (a renamed fence, a missing
;; "$ racket" line) must fail here rather than silently test less.
(check-equal? (length found) 2 "README example count")

(for ([ex (in-list found)])
  (define name (first ex))
  (define dir (make-temporary-file "readme-example-~a" 'directory))
  (dynamic-wind
   void
   (lambda ()
     (define file (build-path dir name))
     (call-with-output-file file (lambda (o) (write-string (second ex) o) (newline o)))
     (define out (open-output-string))
     (define err (open-output-string))
     (define ok?
       (parameterize ([current-output-port out] [current-error-port err]
                      [current-input-port (open-input-string "")]
                      [current-directory dir])
         (system* racket-path (path->string file))))
     (check-true ok? (format "~a exits 0; stderr: ~a" name (get-output-string err)))
     (check-equal? (get-output-string err) "" (format "~a writes nothing to stderr" name))
     (check-equal? (get-output-string out) (third ex) (format "~a output matches README" name)))
   (lambda () (delete-directory/files dir))))
