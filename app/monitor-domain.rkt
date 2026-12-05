#lang racket/base
;; Read-only desktop-independent monitor queries. No legacy protocol types.
(require racket/format
         "state.rkt"
         "../racket/engine/config.rkt"
         "../racket/engine/supervisor.rkt"
         "../racket/capture/manager.rkt"
         "../racket/data/series.rkt")
(provide domain:monitor-snapshot-json
         domain:capture-status-json
         domain:series-window-json
         domain:simulator-start
         domain:simulator-stop)
(define (symbol->string* v) (if (symbol? v) (symbol->string v) (format "~a" v)))

(define (domain:monitor-snapshot-json)
  (define s (sup-status app-supervisor))
  (define capture (cm-status app-capture))
  (define (measurement key)
    (define v (hash-ref s key #f))
    (if (and (real? v) (rational? v)) v 'null))
  (hasheq 'mode (symbol->string* (or (hash-ref s 'mode #f) "idle"))
          'role (symbol->string* (hash-ref s 'role "listener"))
          'offsetNs (measurement 'offset_ns)
          'delayNs (measurement 'delay_ns)
          'freqPpb (measurement 'freq_ppb)
          'captureRunning (and (hash-ref capture 'running #f) #t)))

(define (domain:capture-status-json)
  (define s (cm-status app-capture))
  (define (field key)
    (define v (hash-ref s key #f))
    (if v (symbol->string* v) 'null))
  (hasheq 'running (and (hash-ref s 'running #f) #t)
          'iface (field 'iface)
          'timestampSource (field 'timestamp_source)
          'timestampPrecision (field 'timestamp_precision)))

(define (domain:series-window-json series-id limit)
  (unless (and (exact-integer? limit) (<= 1 limit 5000))
    (raise-argument-error 'series-window-json "integer in 1..5000" limit))
  (define s
    (cond [(string=? series-id "offset") app-offset-series]
          [(string=? series-id "delay") app-delay-series]
          [else (raise-arguments-error 'series-window-json "unknown series" "series" series-id)]))
  (hasheq 'series series-id
          'timestampUnit "ns"
          'valueUnit "ns"
          'points
          (for/list ([p (in-list (series-snapshot s limit))])
            (hasheq 'timestampNs (number->string (car p))
                    'valueNs (cdr p)))))

;; Only explicit simulator requests are accepted on this carrier. Never
;; switch or stop an existing real session through a simulator action.
(define simulator-lock (make-semaphore 1))
(define (domain:simulator-start role)
  (unless (member role '("slave" "grandmaster" "listener"))
    (raise-argument-error 'simulator-start "slave, grandmaster or listener" role))
  (call-with-semaphore simulator-lock
    (lambda ()
      (when (equal? (hash-ref (sup-status app-supervisor) 'mode #f) "real")
        (error 'simulator-start "real session is active"))
      (define r (string->symbol role))
      (define-values (ok reason)
        (sup-start app-supervisor r #f (default-params-for-role r) 'sim))
      (hasheq 'ok ok 'error (or reason 'null)
              'status (domain:monitor-snapshot-json)))))

(define (domain:simulator-stop)
  (call-with-semaphore simulator-lock
    (lambda ()
      (when (equal? (hash-ref (sup-status app-supervisor) 'mode #f) "sim")
        (sup-stop app-supervisor))
      (domain:monitor-snapshot-json))))
