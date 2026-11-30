#lang racket/base
;; The two read-only HELP/INFO files of the pinned December 1977 game, as
;; data with no dependencies, so that source verification (zork/sources.rkt,
;; run by `make sources` before any test library is installed) can use the
;; same trusted list as the game sessions (zork/game-files.rkt). See
;; game-files.rkt for the allowlist's meaning (M4 S10, #171, ADR-0055).
(provide zork-read-only-file-specs)

;; (name1 name2 device directory sha256 size)
(define zork-read-only-file-specs
  '(("MADADV" "HELP" "DSK" "MDL" "00fc24d63869f94d9715ca43d53018c5019ef051d9d6074e113cc5bdafbf2ae1" 4274)
    ("MADADV" "INFO" "DSK" "MDL" "36e6eead79f88df939fbe15ef23856f6ba7e594753b994440c38ed1fb2434aa2" 1527)))
