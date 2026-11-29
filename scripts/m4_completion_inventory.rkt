#lang racket/base
;; Read the definitions installed by the pinned December 1977 sources.
;; This command never starts a game, sets a game flag or invokes a puzzle.
(require racket/file racket/list racket/sequence file/sha1
         "../mdl/loader.rkt" "../mdl/parser.rkt" "../mdl/runtime/core.rkt"
         (only-in "../mdl/replay.rkt" canonical-json-bytes)
         "../zork/persistence.rkt" "../zork/pinned-game-manifest.rkt")

(define root zork-default-source-root)
(define (check-source name content)
  (define pin (assoc name pinned-game-files))
  (unless (and pin
               (equal? (cadr pin) (bytes->hex-string (sha256-bytes (open-input-bytes content)))))
    (error 'm4-inventory "source hash changed for ~a" name)))

(define session
  (make-mdl-session root
                    #:input-port (open-input-string "")
                    #:output-port (open-output-string)
                    #:clock (make-fixed-mdl-clock 250776000) #:time-zone 'utc
                    #:source-verifier check-source))
(define report (mdl-session-load! session "77loadall.mud"))
(unless (equal? (hash-ref report 'status) "PASS")
  (error 'm4-inventory "failed to load the pinned source: ~s" (hash-ref report 'failure)))

(define (global name) (mdl-session-global session name))
(define (call name . args) (apply mdl-session-call session name args))
(define (field object name) (call "NTH" object (global name)))
(define (items sequence)
  (for/list ([i (in-range 1 (add1 (call "LENGTH" sequence)))])
    (call "NTH" sequence i)))
(define (name-of v) (mdl-atom-pname v))
(define (type-name v) (name-of (call "TYPE" v)))
(define (id v field-name) (name-of (field v field-name)))
(define (maybe-id v field-name) (and (mdl-truthy? v) (id v field-name)))

(define dir-type (mdl-session-find-atom session "ATOM"))
(define (exits room)
  (define pairs (items (field room "REXITS")))
  (for/list ([pair (in-slice 2 pairs)])
    (define direction (name-of (call "CHTYPE" (first pair) dir-type)))
    (define target (second pair))
    (case (string->symbol (type-name target))
      [(ROOM)
       (if (equal? direction "#!#!#")
           (hasheq 'direction direction 'placeholder #t)
           (hasheq 'direction direction 'to (id target "RID")))]
      [(CEXIT)
       (hasheq 'direction direction 'to (id (field target "CXROOM") "RID")
               'condition (id target "CXFLAG")
               'action (type-name (field target "CXACTION")))]
      [(NEXIT) (hasheq 'direction direction 'blocked #t)]
      [else (error 'm4-inventory "unsupported exit type ~a" (type-name target))])))

(define rooms
  (sort
   (for/list ([r (in-list (items (global "ROOMS")))])
     (hasheq 'id (id r "RID") 'visit_points (field r "RVAL")
             'action (type-name (field r "RACTION"))
             'light (mdl-truthy? (field r "RLIGHT?"))
             'exits (exits r)
             'initial_objects (map (lambda (o) (id o "OID")) (items (field r "ROBJS")))))
   string<? #:key (lambda (r) (hash-ref r 'id))))
(define objects
  (sort
   (for/list ([o (in-list (items (global "OBJECTS")))])
     (hasheq 'id (id o "OID")
             'discovery_points (field o "OFVAL") 'deposit_points (field o "OTVAL")
             'action (type-name (field o "OACTION"))
             'room (maybe-id (field o "OROOM") "RID")
             'container (maybe-id (field o "OCAN") "OID")
             'contents (map (lambda (i) (id i "OID")) (items (field o "OCONTENTS")))))
   string<? #:key (lambda (o) (hash-ref o 'id))))

;; Source-level declarations give the spelling and line numbers of the
;; actions and clock events without reproducing in-game text.
(define dung (file->bytes (build-path root "77dung.mud")))
(check-source "77dung.mud" dung)
(define (atom-name n)
  (and (eq? (mdl-node-kind n) 'atom) (mdl-node-value n)))
(define declarations
  (let walk ([nodes (parse-mdl (bytes->string/utf-8 dung) #:source "77dung.mud")])
    (append-map
     (lambda (form)
       (cond
         [(and (eq? (mdl-node-kind form) 'form) (pair? (mdl-node-value form)))
          (define parts (mdl-node-value form))
          (define head (atom-name (car parts)))
          (if (member head '("CEVENT" "SADD-ACTION" "ADD-ACTION"))
              (list (hasheq 'constructor head 'line (mdl-node-line form)
                            'name (mdl-node-value (if (equal? head "CEVENT") (last parts) (second parts)))))
              (walk (cdr parts)))]
         [else '()]))
     nodes)))
(define (sum-field key values) (for/sum ([v (in-list values)]) (hash-ref v key)))
(define room-score (sum-field 'visit_points rooms))
(define find-score (sum-field 'discovery_points objects))
(define deposit-score (sum-field 'deposit_points objects))
(define shaft-score (global "LIGHT-SHAFT"))
(define target (global "SCORE-MAX"))
(unless (= target (+ room-score find-score deposit-score shaft-score))
  (error 'm4-inventory "source point ledger does not sum to SCORE-MAX"))
(void
 (write-bytes
  (canonical-json-bytes
   (hasheq 'schema 1 'source_commit pinned-game-commit
           'rooms rooms 'objects objects 'declarations declarations
           'score (hasheq 'rooms room-score 'discovery find-score 'deposit deposit-score
                          'light_shaft shaft-score 'total target)))))
(newline)
