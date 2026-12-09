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
          'programInputSupported #t
          'requestCorrelatedInput #t
          'debugSupported #t
          'debugProtocolVersions (list "1.0")
          'testSupported #t
          'testProtocolVersions (list "1.0")
          'limits (hasheq 'maxHeaderBytes 16384
                          'maxRequestBytes 1048576
                          'maxFrameBytes 4194304
                          'maxResultValueBytes 262144
                          'maxPendingInputBytes 65536)))

(module+ main
  (write-json (mdl-runtime-capabilities))
  (newline))
