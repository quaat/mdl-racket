#lang racket/base
;; Machine-readable MDL-Racket runtime capability reporting (M6A.1).
(require json)
(provide mdl-runtime-capabilities)

(define (detect-racket-vm)
  (case (system-type 'vm)
    [(chez-scheme) "cs"]
    [(racket) "bc"]
    [else (symbol->string (system-type 'vm))]))

(define (mdl-runtime-capabilities)
  (hasheq 'packageVersion "0.1.1"
          'racketVersion (version)
          'racketVm (detect-racket-vm)
          'protocolVersions (list "1.0")
          'persistentSession #t
          'supportedLoadModes (list "fload")
          'structuredResults #t
          'structuredDiagnostics #t
          'interruptSupported #t
          'programInputSupported #t))

(module+ main
  (write-json (mdl-runtime-capabilities))
  (newline))
