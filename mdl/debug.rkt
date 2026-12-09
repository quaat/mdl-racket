#lang racket/base
;; Native MDL source-level debugger controller, inspection, and runner (M6B.2).
(require racket/file racket/list racket/mpair racket/path racket/string
         "parser.rkt" "compiler.rkt" "loader.rkt" "runtime/core.rkt")
(provide make-mdl-debug-controller mdl-debug-controller?
         mdl-debug-terminate-signal?
         debug-set-breakpoints!
         debug-on-file-loaded!
         debug-resume!
         debug-pause!
         debug-terminate!
         debug-stack-trace
         debug-scopes
         debug-variables
         debug-run-file!
         bound-string/status
         safe-format-value/bounded
         strip-lang-mdl-first-line
         mdl-session-eval-lang-mdl!)

(define MAX-INSPECT-STRING-BYTES 65536)
(define MAX-INSPECT-PAGE-ITEMS 100)
(define MAX-INSPECT-DEPTH 16)
(define MAX-INSPECT-NODES 128)

(struct mdl-debug-terminate-signal () #:transparent)

(struct mdl-debug-controller
  (state-sema
   pause-sema
   bps
   raw-bp-specs
   exec-locs
   loaded-sources
   [mode #:mutable]
   [step-target-depth #:mutable]
   [stop-gen #:mutable]
   [paused? #:mutable]
   [terminated? #:mutable]
   [snapshot-frames #:mutable]
   [snapshot-locals #:mutable]
   [snapshot-globals #:mutable]
   [snapshot-oblists #:mutable]
   handles
   [next-handle-id #:mutable])
  #:transparent)

(define (canonical-source p)
  (cond
    [(not p) #f]
    [(string-prefix? p "<") p]
    [else
     (define complete (simplify-path (path->complete-path p) #f))
     (with-handlers ([exn:fail? (lambda (_e) (path->string complete))])
       (path->string (normalize-path complete)))]))

(define (make-mdl-debug-controller)
  (mdl-debug-controller
   (make-semaphore 1)
   (make-semaphore 0)
   (make-hash)
   (make-hash)
   (make-hash)
   (make-hash)
   'run
   0
   0
   #f
   #f
   '()
   '()
   #f
   '()
   (make-hasheq)
   1000))

(define (resolve-bp-for-source ctrl canon-src line)
  (define loaded? (hash-ref (mdl-debug-controller-loaded-sources ctrl) canon-src #f))
  (define file-exec (hash-ref (mdl-debug-controller-exec-locs ctrl) canon-src #f))
  (cond
    [(not (or loaded? file-exec))
     (hasheq 'source canon-src 'line line 'requestedLine line 'verified #f 'status "pending")]
    [(and file-exec (hash-has-key? file-exec line))
     (hasheq 'source canon-src 'line line 'requestedLine line 'verified #t 'status "verified")]
    [file-exec
     (define next-line
       (for/fold ([best #f]) ([k (in-hash-keys file-exec)])
         (if (and (> k line) (or (not best) (< k best))) k best)))
     (if next-line
         (hasheq 'source canon-src
                 'line next-line
                 'requestedLine line
                 'verified #t
                 'status "relocated"
                 'message (format "Relocated from line ~a to executable line ~a" line next-line))
         (hasheq 'source canon-src
                 'line line
                 'requestedLine line
                 'verified #f
                 'status "unverified"
                 'message "No executable MDL form at or after requested line"))]
    [else
     (hasheq 'source canon-src
             'line line
             'requestedLine line
             'verified #f
             'status "unverified"
             'message "No executable locations in file")]))

(define (rebuild-source-bps! ctrl canon-src lines)
  (define resolved
    (for/list ([l (in-list lines)] #:when (exact-positive-integer? l))
      (resolve-bp-for-source ctrl canon-src l)))
  (define active-map (make-hasheq))
  (for ([bp (in-list resolved)])
    (when (hash-ref bp 'verified #f)
      (hash-set! active-map (hash-ref bp 'line) bp)))
  (hash-set! (mdl-debug-controller-bps ctrl) canon-src active-map)
  resolved)

(define (debug-set-breakpoints! ctrl source lines)
  (define canon (canonical-source source))
  (parameterize-break #f
    (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
      (lambda ()
        (hash-set! (mdl-debug-controller-raw-bp-specs ctrl) canon lines)
        (rebuild-source-bps! ctrl canon lines)))))

(define (debug-on-file-loaded! ctrl source [on-bp-changed #f])
  (define canon (canonical-source source))
  (define changed
    (parameterize-break #f
      (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
        (lambda ()
          (hash-set! (mdl-debug-controller-loaded-sources ctrl) canon #t)
          (define lines (hash-ref (mdl-debug-controller-raw-bp-specs ctrl) canon #f))
          (if lines
              (rebuild-source-bps! ctrl canon lines)
              '())))))
  (when on-bp-changed
    (for ([bp (in-list changed)])
      (on-bp-changed bp))))

(define (alloc-handle! ctrl kind payload)
  (define id (mdl-debug-controller-next-handle-id ctrl))
  (set-mdl-debug-controller-next-handle-id! ctrl (+ id 1))
  (hash-set! (mdl-debug-controller-handles ctrl)
             id
             (list (mdl-debug-controller-stop-gen ctrl) kind payload))
  id)

(define (trigger-stop! ctrl reason loc on-stopped)
  (define stop-info
    (parameterize-break #f
      (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
        (lambda ()
          (define next-gen (+ (mdl-debug-controller-stop-gen ctrl) 1))
          (set-mdl-debug-controller-stop-gen! ctrl next-gen)
          (set-mdl-debug-controller-paused?! ctrl #t)
          (set-mdl-debug-controller-mode! ctrl 'run)
          (set-mdl-debug-controller-snapshot-frames! ctrl (current-mdl-debug-frames))
          (set-mdl-debug-controller-snapshot-locals! ctrl (mdl-debug-locals-snapshot))
          (set-mdl-debug-controller-snapshot-globals! ctrl (mdl-debug-globals-snapshot))
          (set-mdl-debug-controller-snapshot-oblists! ctrl (mdl-debug-oblists-snapshot))
          (hash-clear! (mdl-debug-controller-handles ctrl))
          next-gen))))
  (when on-stopped
    (on-stopped reason stop-info loc))
  (sync/enable-break (mdl-debug-controller-pause-sema ctrl))
  (when (mdl-debug-controller-terminated? ctrl)
    (raise (mdl-debug-terminate-signal))))

(define (debug-make-hook ctrl #:on-stopped [on-stopped #f])
  (lambda (_event loc)
    (when (mdl-debug-controller-terminated? ctrl)
      (raise (mdl-debug-terminate-signal)))
    (define depth (length (current-mdl-debug-frames)))
    (define canon-src (and loc (canonical-source (mdl-source-loc-source loc))))
    (define line (and loc (mdl-source-loc-line loc)))
    (define stop-reason
      (parameterize-break #f
        (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
          (lambda ()
            (define m (mdl-debug-controller-mode ctrl))
            (define target (mdl-debug-controller-step-target-depth ctrl))
            (cond
              [(mdl-debug-controller-terminated? ctrl) 'terminate]
              [(eq? m 'pause) "pause"]
              [(eq? m 'step-in) "step"]
              [(and (eq? m 'step-over) (<= depth target)) "step"]
              [(and (eq? m 'step-out) (< depth target)) "step"]
              [(and canon-src line
                    (let ([fmap (hash-ref (mdl-debug-controller-bps ctrl) canon-src #f)])
                      (and fmap (hash-has-key? fmap line))))
               "breakpoint"]
              [else #f])))))
    (cond
      [(eq? stop-reason 'terminate) (raise (mdl-debug-terminate-signal))]
      [(string? stop-reason) (trigger-stop! ctrl stop-reason loc on-stopped)])))

(define (debug-resume! ctrl mode)
  (define woke?
    (parameterize-break #f
      (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
        (lambda ()
          (define was-paused (mdl-debug-controller-paused? ctrl))
          (define frames (mdl-debug-controller-snapshot-frames ctrl))
          (set-mdl-debug-controller-step-target-depth! ctrl (length frames))
          (set-mdl-debug-controller-mode! ctrl mode)
          (set-mdl-debug-controller-stop-gen! ctrl (+ (mdl-debug-controller-stop-gen ctrl) 1))
          (set-mdl-debug-controller-paused?! ctrl #f)
          (hash-clear! (mdl-debug-controller-handles ctrl))
          was-paused))))
  (when woke?
    (semaphore-post (mdl-debug-controller-pause-sema ctrl)))
  woke?)

(define (debug-pause! ctrl)
  (parameterize-break #f
    (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
      (lambda ()
        (set-mdl-debug-controller-mode! ctrl 'pause)))))

(define (debug-terminate! ctrl)
  (define was-paused
    (parameterize-break #f
      (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
        (lambda ()
          (set-mdl-debug-controller-terminated?! ctrl #t)
          (define p (mdl-debug-controller-paused? ctrl))
          (set-mdl-debug-controller-paused?! ctrl #f)
          (hash-clear! (mdl-debug-controller-handles ctrl))
          p))))
  (when was-paused
    (semaphore-post (mdl-debug-controller-pause-sema ctrl))))

(define (bound-string/status s [max-bytes MAX-INSPECT-STRING-BYTES])
  (define bstr (string->bytes/utf-8 s))
  (cond
    [(<= (bytes-length bstr) max-bytes)
     (values s #f)]
    [(< max-bytes 3)
     (values (substring "..." 0 (max 0 max-bytes)) #t)]
    [else
     (define budget (- max-bytes 3))
     (let loop ([end (min (string-length s) budget)])
       (define sub (substring s 0 end))
       (if (<= (bytes-length (string->bytes/utf-8 sub)) budget)
           (values (string-append sub "...") #t)
           (loop (max 0 (quotient (* end 3) 4)))))]))

(define (bound-string s)
  (define-values (res _t) (bound-string/status s))
  res)

(define (safe-type-name val)
  (with-handlers ([exn:fail? (lambda (_e) 'UNKNOWN)])
    (mdl-type-name val)))

(define (safe-mpair-items pair max-items)
  (let loop ([cur pair] [n 0] [seen '()] [acc '()])
    (cond
      [(null? cur) (values (reverse acc) #f #f)]
      [(not (mpair? cur))
       (values (reverse (cons (cons "tail" cur) acc)) #f #t)]
      [(memq cur seen)
       (values (reverse acc) #t #f)]
      [(>= n max-items)
       (values (reverse acc) #f #t)]
      [else
       (loop (mcdr cur) (+ n 1) (cons cur seen)
             (cons (cons (number->string (+ n 1)) (mcar cur)) acc))])))

(struct fmt-budget ([bytes-left #:mutable] [nodes-left #:mutable] [truncated? #:mutable]) #:transparent)

(define (fmt-consume-bytes! budget str)
  (define len (bytes-length (string->bytes/utf-8 str)))
  (set-fmt-budget-bytes-left! budget (max 0 (- (fmt-budget-bytes-left budget) len)))
  str)

(define (fmt-bound-text! budget s [pre-truncated? #f])
  (define avail (max 0 (fmt-budget-bytes-left budget)))
  (define-values (res t?) (bound-string/status s avail))
  (when (or pre-truncated? t?)
    (set-fmt-budget-truncated?! budget #t))
  (fmt-consume-bytes! budget res))

;; Strictly side-effect-free object formatting (never invokes EVALTYPE/APPLYTYPE/PRINTTYPE).
;; Uses a shared rendering budget across bytes, visited nodes, and recursion depth.
;; Returns (values formatted-string truncated?).
(define (safe-format-value/bounded val [seen '()] [depth 0]
                                   [max-bytes MAX-INSPECT-STRING-BYTES]
                                   [max-nodes MAX-INSPECT-NODES])
  (define budget (fmt-budget max-bytes max-nodes #f))
  (define raw (safe-format-with-budget val seen depth budget))
  (define-values (str str-trunc?) (bound-string/status raw max-bytes))
  (values str (or (fmt-budget-truncated? budget) str-trunc?)))

(define (safe-format-with-budget val seen depth budget)
  (cond
    [(>= depth MAX-INSPECT-DEPTH)
     (set-fmt-budget-truncated?! budget #t)
     (fmt-consume-bytes! budget "#<MAX-DEPTH>")]
    [(<= (fmt-budget-nodes-left budget) 0)
     (set-fmt-budget-truncated?! budget #t)
     "#<MAX-NODES>"]
    [(<= (fmt-budget-bytes-left budget) 0)
     (set-fmt-budget-truncated?! budget #t)
     "..."]
    [else
     (set-fmt-budget-nodes-left! budget (- (fmt-budget-nodes-left budget) 1))
     (cond
       [(mdl-unassigned-value? val) (fmt-consume-bytes! budget "#<UNASSIGNED>")]
       [(mdl-string? val)
        (define raw (mdl-string-content val))
        (define avail (max 0 (fmt-budget-bytes-left budget)))
        ;; Slice before format "~s" so huge strings never allocate full escaped copies.
        (define-values (slice pre-trunc?)
          (if (> (string-length raw) avail)
              (values (substring raw 0 avail) #t)
              (values raw #f)))
        (fmt-bound-text! budget (format "~s" slice) pre-trunc?)]
       [(number? val) (fmt-bound-text! budget (format "~a" val))]
       [(boolean? val) (fmt-consume-bytes! budget (if val "#t" "#f"))]
       [(mdl-false? val) (fmt-consume-bytes! budget "#FALSE (...)")]
       [(mdl-atom? val)
        (fmt-bound-text! budget (mdl-atom-pname val))]
       [(mdl-word? val) (fmt-bound-text! budget (format "#WORD ~a" (mdl-word-bits val)))]
       [(null? val) (fmt-consume-bytes! budget "()")]
       [(memq val seen) (fmt-consume-bytes! budget "#<CYCLE>")]
       [(mpair? val)
        (define next-seen (cons val seen))
        (define-values (items cycle? more?) (safe-mpair-items val 8))
        (when more? (set-fmt-budget-truncated?! budget #t))
        (define preview
          (let loop ([rest items] [acc '()])
            (cond
              [(null? rest) (reverse acc)]
              [(or (<= (fmt-budget-bytes-left budget) 0)
                   (<= (fmt-budget-nodes-left budget) 0))
               (set-fmt-budget-truncated?! budget #t)
               (reverse (cons "..." acc))]
              [else
               (define s (safe-format-with-budget (cdr (car rest)) next-seen (+ depth 1) budget))
               (loop (cdr rest) (cons s acc))])))
        (define suffix (cond [cycle? " #<CYCLE>"] [more? " ..."] [else ""]))
        (format "(~a~a)" (string-join preview " ") suffix)]
       [(mdl-form? val)
        (define next-seen (cons val seen))
        (define elems (with-handlers ([exn:fail? (lambda (_e) '())]) (form-elements val)))
        (define more? (> (length elems) 8))
        (when more? (set-fmt-budget-truncated?! budget #t))
        (define preview
          (let loop ([rest (take elems (min 8 (length elems)))] [acc '()])
            (cond
              [(null? rest) (reverse acc)]
              [(or (<= (fmt-budget-bytes-left budget) 0)
                   (<= (fmt-budget-nodes-left budget) 0))
               (set-fmt-budget-truncated?! budget #t)
               (reverse (cons "..." acc))]
              [else
               (define s (safe-format-with-budget (car rest) next-seen (+ depth 1) budget))
               (loop (cdr rest) (cons s acc))])))
        (define suffix (if more? " ..." ""))
        (format "<~a~a>" (string-join preview " ") suffix)]
       [(mdl-array? val)
        (fmt-bound-text! budget (format "#<~a len=~a>" (mdl-array-kind val) (mdl-array-length val)))]
       [(mdl-segment? val) (fmt-consume-bytes! budget "#<SEGMENT>")]
       [(mdl-function? val) (fmt-consume-bytes! budget "#<FUNCTION>")]
       [(mdl-macro? val) (fmt-consume-bytes! budget "#<MACRO>")]
       [else (fmt-bound-text! budget (format "#<~a>" (safe-type-name val)))])]))

(define (safe-format-value val [seen '()])
  (define-values (s _t?) (safe-format-value/bounded val seen 0 MAX-INSPECT-STRING-BYTES))
  s)

(define (form-elements-raw val)
  (with-handlers ([exn:fail? (lambda (_e) '())])
    (mdl-list->list (with-handlers ([exn:fail? (lambda (_e) '())]) (form-elements val)))))

(define (expandable? val)
  (or (mpair? val) (mdl-form? val) (mdl-array? val)))

(define (frame->hash f)
  (define loc (mdl-debug-frame-loc f))
  (define base
    (hasheq 'id (mdl-debug-frame-id f)
            'name (or (mdl-debug-frame-name f) (format "<~a>" (mdl-debug-frame-kind f)))
            'kind (symbol->string (mdl-debug-frame-kind f))
            'attribution (if loc (symbol->string (mdl-source-loc-attribution loc)) "unknown")))
  (define with-src
    (if (and loc (mdl-source-loc-source loc))
        (hash-set base 'source (mdl-source-loc-source loc))
        base))
  (define with-line
    (if (and loc (mdl-source-loc-line loc))
        (hash-set with-src 'line (mdl-source-loc-line loc))
        with-src))
  (if (and loc (mdl-source-loc-column loc))
      (hash-set with-line 'column (mdl-source-loc-column loc))
      with-line))

(define (debug-stack-trace ctrl [start 0] [levels 50])
  (parameterize-break #f
    (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
      (lambda ()
        (if (not (mdl-debug-controller-paused? ctrl))
            (hasheq 'error "NOT_PAUSED" 'frames '() 'totalFrames 0)
            (let* ([frames (mdl-debug-controller-snapshot-frames ctrl)]
                   [total (length frames)]
                   [sliced (take (drop frames (min start total))
                                 (min levels (max 0 (- total start))))])
              (hasheq 'frames (map frame->hash sliced)
                      'totalFrames total)))))))

(define (debug-scopes ctrl frame-id)
  (parameterize-break #f
    (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
      (lambda ()
        (if (not (mdl-debug-controller-paused? ctrl))
            (hasheq 'error "STALE_REFERENCE")
            (let ([frame (for/first ([f (in-list (mdl-debug-controller-snapshot-frames ctrl))]
                                     #:when (= (mdl-debug-frame-id f) frame-id))
                           f)])
              (if (not frame)
                  (hasheq 'error "STALE_REFERENCE")
                  (let ([locals-ref (alloc-handle! ctrl 'locals frame)]
                        [globals-ref (alloc-handle! ctrl 'globals (mdl-debug-controller-snapshot-globals ctrl))]
                        [oblists-ref (alloc-handle! ctrl 'oblists (mdl-debug-controller-snapshot-oblists ctrl))])
                    (hasheq 'scopes
                            (list (hasheq 'name "Locals" 'variablesReference locals-ref 'expensive #f)
                                  (hasheq 'name "Globals" 'variablesReference globals-ref 'expensive #f)
                                  (hasheq 'name "OBLISTs" 'variablesReference oblists-ref 'expensive #t)))))))))))

(define (collect-locals-entries locals-stack frame)
  (define depth (mdl-debug-frame-locals-depth frame))
  (define total (length locals-stack))
  (define relevant (take locals-stack (min total (max 1 depth))))
  (define seen (make-hasheq))
  (define out '())
  (for ([tbl (in-list relevant)])
    (for ([(atom val) (in-hash tbl)])
      (unless (hash-has-key? seen atom)
        (hash-set! seen atom #t)
        (set! out (cons (cons (mdl-atom-pname atom) val) out)))))
  (reverse out))

(define (debug-variables ctrl var-ref [start 0] [count 100])
  (define limit (min MAX-INSPECT-PAGE-ITEMS (max 1 count)))
  (parameterize-break #f
    (call-with-semaphore (mdl-debug-controller-state-sema ctrl)
      (lambda ()
        (define entry (hash-ref (mdl-debug-controller-handles ctrl) var-ref #f))
        (cond
          [(or (not (mdl-debug-controller-paused? ctrl))
               (not entry)
               (not (= (car entry) (mdl-debug-controller-stop-gen ctrl))))
           (hasheq 'error "STALE_REFERENCE")]
          [else
           (define kind (cadr entry))
           (define payload (caddr entry))
           (define raw-items
             (case kind
               [(locals)
                (collect-locals-entries (mdl-debug-controller-snapshot-locals ctrl) payload)]
               [(globals)
                (for/list ([(atom val) (in-hash payload)])
                  (cons (mdl-atom-pname atom) val))]
               [(oblists)
                (for/list ([pair (in-list payload)])
                  (cons (format "~a" (car pair)) (cdr pair)))]
               [(oblist-pnames)
                (for/list ([pname (in-list payload)] [idx (in-naturals)])
                  (cons (number->string idx) pname))]
               [(list)
                (define-values (items _cycle? _more?) (safe-mpair-items payload 10000))
                items]
               [(form)
                (with-handlers ([exn:fail? (lambda (_e) '())])
                  (for/list ([el (in-list (form-elements payload))] [idx (in-naturals 1)])
                    (cons (number->string idx) el)))]
               [(array)
                (for/list ([idx (in-range 1 (add1 (mdl-array-length payload)))])
                  (cons (number->string idx) (mdl-nth payload idx)))]
               [else '()]))
           (define total (length raw-items))
           (define sliced (take (drop raw-items (min start total))
                                (min limit (max 0 (- total start)))))
           (define vars
             (for/list ([item (in-list sliced)])
               (define k (car item))
               (define v (cdr item))
               (cond
                 [(and (eq? kind 'oblists) (list? v))
                  (define child-ref (alloc-handle! ctrl 'oblist-pnames v))
                  (hasheq 'name k
                          'value (format "OBLIST (~a atoms)" (length v))
                          'type "OBLIST"
                          'variablesReference child-ref)]
                 [else
                  (define child-ref
                    (cond
                      [(mpair? v) (alloc-handle! ctrl 'list v)]
                      [(mdl-form? v) (alloc-handle! ctrl 'form v)]
                      [(mdl-array? v) (alloc-handle! ctrl 'array v)]
                      [else 0]))
                  (hasheq 'name k
                          'value (safe-format-value v)
                          'type (if (mdl-unassigned-value? v)
                                    "UNASSIGNED"
                                    (format "~a" (safe-type-name v)))
                          'variablesReference child-ref)])))
           (hasheq 'variables vars 'totalVariables total)])))))

(define (strip-lang-mdl-first-line text)
  ;; Preserve exact 1-based line numbers by replacing only line 1 `#lang mdl...` with empty line
  (define idx
    (for/first ([i (in-range (string-length text))]
                #:when (char=? (string-ref text i) #\newline))
      i))
  (define first-line (if idx (substring text 0 idx) text))
  (if (regexp-match? #px"^\\s*#lang\\s+mdl(\\s|$)" first-line)
      (if idx (substring text idx) "")
      text))

(define (mdl-session-eval-lang-mdl! session canon-entry [raw-text #f]
                                     #:on-before-eval [on-before-eval #f])
  (define text (or raw-text (file->string canon-entry)))
  (define source-text (strip-lang-mdl-first-line text))
  (mdl-session-call-in-session
   session
   (lambda ()
     (define (read-eval percent-node)
       (define value (eval (compile-expression (mdl-node-value percent-node))))
       (mdl-node 'read-value (mdl-register-read-value! value)
                 (mdl-node-line percent-node) (mdl-node-column percent-node)))
     (define next-node
       (make-mdl-node-reader source-text #:source canon-entry #:read-eval read-eval))
     (define nodes
       (let loop ([acc '()])
         (define n (next-node))
         (if (or (not n) (eof-object? n)) (reverse acc) (loop (cons n acc)))))
     (define compiled-forms
       (parameterize ([current-mdl-compile-source canon-entry])
         (compile-program nodes)))
     (when on-before-eval
       (on-before-eval))
     (for ([form (in-list compiled-forms)])
       (eval form)))))

(define (debug-run-file! ctrl mode root-dir entry-file
                         #:output-port [output-port (current-output-port)]
                         #:input-port [input-port (current-input-port)]
                         #:stop-on-entry? [stop-on-entry? #f]
                         #:on-stopped [on-stopped #f]
                         #:on-breakpoint-changed [on-bp-changed #f])
  (define canon-entry (canonical-source entry-file))
  (define canon-root (canonical-source root-dir))
  (define session (make-mdl-session canon-root #:output-port output-port #:input-port input-port))
  (define hook (debug-make-hook ctrl #:on-stopped on-stopped))
  (when stop-on-entry?
    (debug-pause! ctrl))

  (parameterize ([current-mdl-debug-hook hook]
                 [current-mdl-compile-debug? #t]
                 [current-mdl-executable-locations (mdl-debug-controller-exec-locs ctrl)]
                 [current-mdl-load-observer
                  (lambda (loaded-path)
                    (debug-on-file-loaded! ctrl loaded-path on-bp-changed))])
    (with-handlers ([mdl-debug-terminate-signal?
                     (lambda (_t) (hasheq 'status "terminated" 'exitCode 0))])
      (with-handlers ([exn:fail?
                       (lambda (e)
                         (trigger-stop! ctrl "exception"
                                        (and (pair? (current-mdl-debug-frames))
                                             (mdl-debug-frame-loc (car (current-mdl-debug-frames))))
                                        (lambda (reason gen loc)
                                          (when on-stopped
                                            (on-stopped reason gen loc (exn-message e)))))
                         (hasheq 'status "error" 'exitCode 1 'message (exn-message e)))])
      (cond
        [(equal? mode "fload-loader")
         (define rel-entry
           (path->string (find-relative-path (string->path canon-root) (string->path canon-entry))))
         (define res (mdl-session-load! session rel-entry))
         (if (equal? (hash-ref res 'status "FAIL") "FAIL")
             (let* ([fail (hash-ref res 'failure #f)]
                    [msg (if (hash? fail)
                             (format "~a" (hash-ref fail 'exception "Load failed"))
                             "Load failed")])
               (trigger-stop! ctrl "exception"
                              (and (pair? (current-mdl-debug-frames))
                                   (mdl-debug-frame-loc (car (current-mdl-debug-frames))))
                              (lambda (reason gen loc)
                                (when on-stopped
                                  (on-stopped reason gen loc msg))))
               (hasheq 'status "error" 'exitCode 1 'message msg))
             (hasheq 'status "ok" 'exitCode 0))]
        [else
         (mdl-with-debug-frame
          'top-level "<program>" (mdl-source-loc canon-entry 1 1 'original)
          (lambda ()
            (mdl-session-eval-lang-mdl!
             session canon-entry
             #:on-before-eval (lambda () (debug-on-file-loaded! ctrl canon-entry on-bp-changed)))
            (hasheq 'status "ok" 'exitCode 0)))])))))
