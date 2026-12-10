#lang racket/base

;; Glaze monitor with explicit simulator control. Real engine/capture actions are not
;; exposed until the qualification and explicit control surfaces migrate.
(require glaze/app glaze/api glaze/api-macros glaze/types
         racket/runtime-path "../app/monitor-domain.rkt")
(provide api)
;; Workers must outlive the HTTP request custodian that starts them.
(define host-custodian (current-custodian))
(define-api-routes api
  [(POST "api/health" #:returns GValue)
   (health) (hasheq 'ok #t 'carrier "glaze")]
  [(POST "api/monitor/snapshot" #:returns GValue)
   (snapshot) (domain:monitor-snapshot-json)]
  [(POST "api/capture/status" #:returns GValue)
   (captureStatus) (domain:capture-status-json)]
  [(POST "api/monitor/series" #:returns GValue)
   (seriesWindow [seriesId GString] [limit GInt64])
   (domain:series-window-json seriesId limit)]
  [(POST "api/simulator/start" #:returns GValue)
   (startSimulator [role GString]) (parameterize ([current-custodian host-custodian])
     (domain:simulator-start role))]
  [(POST "api/simulator/stop" #:returns GValue)
   (stopSimulator) (domain:simulator-stop)])
(define-runtime-path public-dir "web")
(module+ main
  (define-values (_kind stop)
    (run-app #:public-dir public-dir #:api api
             #:transport 'http #:api-token #t
             #:app-id "gptp-studio" #:title "gPTP Studio"
             #:width 1280 #:height 850))
  (dynamic-wind void stop (lambda () (domain:simulator-stop))))
