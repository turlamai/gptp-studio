#lang racket/base

;; Host-independent bounded time series. Absolute indices survive eviction;
;; only an explicit reset starts a new index space.
(provide make-series series-push! series-snapshot series-length
         series-clear! series-last series-watermark
         series-window-state series-drain-samples!)

(struct series (ring head size appended drained lock) #:mutable)

(define (make-series [cap 21600])
  (unless (and (exact-positive-integer? cap) (<= cap (expt 2 24)))
    (raise-argument-error 'make-series "positive integer <= 2^24" cap))
  (series (make-vector cap #f) 0 0 0 0 (make-semaphore 1)))

(define (locked s thunk)
  (call-with-semaphore (series-lock s) thunk))
(define (capacity s) (vector-length (series-ring s)))
(define (sample-at s offset)
  (vector-ref (series-ring s) (modulo (+ (series-head s) offset) (capacity s))))
(define (latest s)
  (and (positive? (series-size s)) (sample-at s (sub1 (series-size s)))))
(define (series-last s) (locked s (lambda () (latest s))))
(define (series-length s) (locked s (lambda () (series-size s))))
(define (series-watermark s) (locked s (lambda () (series-appended s))))

(define (series-push! s _t v)
  (unless (real? v) (raise-argument-error 'series-push! "real?" v))
  (define value (inexact->exact (floor v)))
  (locked s
    (lambda ()
      (define base (inexact->exact (floor (* (current-inexact-milliseconds) 1000000))))
      (define last (latest s))
      (define ts (if last (max base (add1 (car last))) base))
      (unless (and (<= 0 ts (sub1 (expt 2 63)))
                   (<= (- (expt 2 63)) value (sub1 (expt 2 63)))
                   (< (series-appended s) (sub1 (expt 2 64))))
        (raise-arguments-error 'series-push! "sample or index outside supported range"))
      (define pos (modulo (+ (series-head s) (series-size s)) (capacity s)))
      (vector-set! (series-ring s) pos (cons ts value))
      (if (= (series-size s) (capacity s))
          (set-series-head! s (modulo (add1 (series-head s)) (capacity s)))
          (set-series-size! s (add1 (series-size s))))
      (set-series-appended! s (add1 (series-appended s)))
      (void))))

(define (series-window-state s)
  (locked s (lambda ()
    (values (for/list ([i (in-range (series-size s))]) (sample-at s i))
            (series-appended s)))))

(define (series-snapshot s [max-points #f])
  (when max-points
    (unless (exact-positive-integer? max-points)
      (raise-argument-error 'series-snapshot "exact-positive-integer?" max-points)))
  (define-values (all _) (series-window-state s))
  (define stride (if max-points (max 1 (ceiling (/ (length all) max-points))) 1))
  (for/list ([p (in-list all)] [i (in-naturals)] #:when (zero? (modulo i stride))) p))

(define (series-clear! s)
  (locked s (lambda ()
    (vector-fill! (series-ring s) #f)
    (set-series-head! s 0)
    (set-series-size! s 0)
    (set-series-appended! s 0)
    (set-series-drained! s 0)
    (void))))

;; Return plain samples and the first absolute index atomically. Encoding
;; belongs to the transport adapter, not this store.
(define (series-drain-samples! s)
  (locked s (lambda ()
    (define end (series-appended s))
    (define oldest (- end (series-size s)))
    (define first (max oldest (series-drained s)))
    (define samples
      (for/list ([i (in-range first end)]) (sample-at s (- i oldest))))
    (set-series-drained! s end)
    (values samples first))))
