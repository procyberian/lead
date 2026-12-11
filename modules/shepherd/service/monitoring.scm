;; monitor.scm -- Monitoring service.
;; Copyright (C) 2023-2026 Ludovic Courtès <ludo@gnu.org>
;;
;; This file is part of the GNU Shepherd.
;;
;; The GNU Shepherd is free software; you can redistribute it and/or modify it
;; under the terms of the GNU General Public License as published by
;; the Free Software Foundation; either version 3 of the License, or (at
;; your option) any later version.
;;
;; The GNU Shepherd is distributed in the hope that it will be useful, but
;; WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with the GNU Shepherd.  If not, see <https://www.gnu.org/licenses/>.

(define-module (shepherd service monitoring)
  #:use-module ((shepherd comm) #:select (%current-client-socket))
  #:use-module (shepherd service)
  #:use-module (shepherd settings)
  #:use-module (shepherd support)
  #:use-module (shepherd process)
  #:use-module ((fibers) #:hide (sleep))
  #:use-module (fibers channels)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-9)
  #:use-module (srfi srfi-26)
  #:use-module (srfi srfi-34)
  #:use-module (ice-9 format)
  #:autoload   (ice-9 ftw) (scandir)
  #:use-module (ice-9 match)
  #:use-module (ice-9 vlist)
  #:export (monitoring-service))

;;; Commentary:
;;;
;;; The monitoring can collect metrics about processes associated with running
;;; services: resident set size (RSS), virtual memory size, etc.  Those data
;;; points are collected in a ring buffer and can be emitted as
;;; comma-separated values (CSV).
;;;
;;; The assumption is that the set of services being monitored can change over
;;; time.  However, the set of metrics is fixed statically, mostly as a way to
;;; simplify the implementation.
;;;
;;; Code:

;; Metric about running processes.
(define-record-type <metric>
  (metric name procedure)
  metric?
  (name      metric-name)
  (procedure metric-procedure))

(define %metrics
  ;; Metrics collected for each service.
  (list (metric 'resident-set-size process-statistics-resident-set-size)
        (metric 'virtual-memory-size process-statistics-virtual-memory-size)
        (metric 'cpu-time process-statistics-cpu-time)))

;; Statistics collected over running services.
(define-record-type <statistics>
  (%statistics services data)
  statistics?
  (services statistics-services)            ;service name -> index
  (data     statistics-data))               ;vector of time-series

(define (statistics)
  "Return empty statistics."
  (%statistics vlist-null '#()))

(define (statistics-service-index stats name)
  "Return the index of the time series for service @var{name} in @var{stats}."
  (assert (symbol? name))
  (match (vhash-assq name (statistics-services stats))
    (#f #f)
    ((_ . index) index)))

(define (statistics-for-services stats services)
  "Return @var{stats}, potentially allocating more space so each of
@var{services} has a slot for its time series."
  (define indexes
    (fold (lambda (service allocation)
            (let ((name (service-canonical-name service)))
              (match (vhash-assq name allocation)
                (#f (vhash-consq name (vlist-length allocation)
                                 allocation))
                ((_ . index) allocation))))
          (statistics-services stats)
          services))

  (define data
    (let ((vector (make-vector (vlist-length indexes)
                               (time-series)))
          (source (statistics-data stats)))
      (let loop ((i 0))
        (unless (>= i (vector-length source))
          (vector-set! vector i (vector-ref source i))
          (loop (+ 1 i))))
      vector))

  (%statistics indexes data))

(define (statistics-service-time-series stats service)
  "Return the time series associated with @var{service}, a symbol, in
@var{stats}, or @code{#f} if not could be found."
  (match (statistics-service-index stats service)
    (#f #f)
    (index (vector-ref (statistics-data stats) index))))

;; Time series: a set of samples and associated timestamps.
(define-record-type <time-series>
  (%time-series timestamps data)
  time-series?
  (timestamps  time-series-timestamps)            ;ring buffer of integers
  (data        time-series-data))                 ;list of ring buffers

(define %sample-size
  ;; Maximum number of samples per metric in each time series.
  1000)

(define (time-series)
  "Return a new empty time series to collect @code{%metrics}."
  (%time-series (ring-buffer %sample-size)
                (make-list (length %metrics)
                           (ring-buffer %sample-size))))

(define (log-monitoring-stats)
  "Log info about useful metrics: heap size, open file descriptors, etc."
  (local-output (l10n "service names: ~a; heap: ~,2f MiB; file descriptors: ~a")
                (service-name-count)
                (/ (assoc-ref (gc-stats) 'heap-size) (expt 2. 20))
                (length
                 (or (scandir "/proc/self/fd"
                              (lambda (file)
                                (not (member file '("." "..")))))
                     '()))))

(define (collect-service-metrics service)
  "Return a list of data points for @var{service}, collected for each metric.
Return @code{#f} is @var{service} has no associated process, and thus no
applicable metrics."
  (let* ((value (service-running-value service))
         (stats (and (process? value)
                     (catch-system-error
                      (process-statistics (process-id value))))))
    (and stats
         (map (lambda (metric)
                ((metric-procedure metric) stats))
              %metrics))))

(define (update-time-series series timestamp data)
  "Add @var{data}, a set of samples for all known metrics taken at
@var{timestamp}, to @var{series}, a time series."
  (assert (= (length data) (length %metrics)))
  (%time-series (ring-buffer-insert timestamp
                                    (time-series-timestamps series))
                (map ring-buffer-insert data (time-series-data series))))

(define (update-service-statistics! stats name timestamp data)
  "Record @var{data}, samples taken at @var{timestamp} for service @var{name},
to @var{stats}."
  (let* ((index (statistics-service-index stats name))
         (series (vector-ref (statistics-data stats) index)))
    (vector-set! (statistics-data stats) index
                 (update-time-series series timestamp data))
    stats))

(define (update-statistics services stats)
  "Return @var{stats} updated with sampled metrics for each one of
@var{services}."
  (let ((now (car (gettimeofday))))
    (fold (lambda (service stats)
            (match (collect-service-metrics service)
              (#f
               ;; No applicable metrics for SERVICE so keep STATS unchanged.
               stats)
              (data
               (let ((name (service-canonical-name service)))
                 (update-service-statistics! stats name now data)))))
          (statistics-for-services stats services)
          services)))

(define (dump-statistics stats service port)
  "Extract from @var{stats} statistics for @var{service}, a symbol, and write
them to @var{port}."
  (define (zero-if-false value)
    (or value 0))

  (check-argument-types (statistics? stats)
                        (symbol? service)
                        (port? port))

  (match (statistics-service-time-series stats service)
    (#f
     (raise (formatted-message (l10n "no statistics for service '~a'")
                               service)))
    (series
     (format port "time,~a~%"
             (string-join (map (compose symbol->string metric-name)
                               %metrics)
                          ","))
     (let loop ((timestamps (ring-buffer->list
                             (time-series-timestamps series)))
                (values (map ring-buffer->list (time-series-data series))))
       (match timestamps
         ((timestamp . rest)
          (assert (every pair? values))
          (format port "~a~{,~a~}~%"
                  timestamp
                  (map (compose zero-if-false car) values))
          (loop rest (map cdr values)))
         (()
          #f))))))

(define default-monitoring-period
  ;; Default logging period, in seconds.
  (make-parameter (* 20 60)))

(define* (run-monitoring-service channel
                                 #:key
                                 (period (default-monitoring-period)))
  (log-monitoring-stats)
  (let loop ((period period)
             (stats (statistics)))
    (match (get-message* channel period 'log)
      ('stop
       (log-monitoring-stats)                     ;one last time
       (local-output (l10n "Terminating shepherd monitoring."))
       #f)
      ('log
       (log-monitoring-stats)
       (let ((services (service-list)))
         (loop period (update-statistics services stats))))
      ('clear
       (local-output (l10n "Clearing service statistics."))
       (loop period (statistics)))
      (('statistics reply)
       (put-message reply stats)
       (loop period stats))
      (('set-period new-period)
       (if (> new-period 0)
           (begin
             (local-output (l10n "Monitoring logging period changed to ~a second."
                                 "Monitoring logging period changed to ~a seconds."
                                 new-period)
                           new-period)
             (loop new-period stats))
           (begin
             (local-output
              (l10n "~a: invalid number; expected a positive integer~%")
              new-period)
             (loop period stats)))))))

(define (monitoring-statistics channel)
  "Return statistics obtained by the monitoring service."
  (let ((reply (make-channel)))
    (put-message channel `(statistics ,reply))
    (get-message reply)))

(define* (spawn-monitoring-service #:key (period (default-monitoring-period)))
  "Spawn the monitoring service and return a channel to communicate with it."
  (let ((channel (make-channel)))
    (spawn-fiber
     (lambda ()
       (run-monitoring-service channel
                               #:period period)))
    channel))

(define* (monitoring-service #:key
                             (period (default-monitoring-period)))
  "Return a service that will monitor shepherd resource usage by printing it
every @var{period} seconds."
  (with-delayed-translation
    (service
     '(monitoring)
     #:documentation
     (l10n "Periodically log shepherd resource usage information.")
     #:requirement '()
     #:start (lambda args
               (spawn-monitoring-service #:period
                                         (service-setting-value
                                          (current-service)
                                          'period)))
     #:stop (lambda (channel)
              (put-message channel 'stop)
              #f)
     #:settings
     (list (setting 'period &integer period
                    #:documentation (l10n "Logging period in seconds.")))
     #:post-settings-change
     (lambda (service)
       (when (service-running-value service)
         (put-message (service-running-value service)
                      `(set-period
                        ,(service-setting-value service 'period)))))
     #:actions
     (append setting-actions
             (list (action
                    'log
                    (lambda (channel)
                      ;; Write 'shepherd' stats on the client stream and also
                      ;; trigger statistics collection.
                      (log-monitoring-stats)
                      (put-message channel 'log))
                    (l10n "Log monitoring info right away."))
                   (action
                    'dump
                    (lambda (channel service)
                      (catch-system-error
                       (dump-statistics (monitoring-statistics channel)
                                        (string->symbol service)
                                        (%current-client-socket))))
                    (l10n "Dump statistics for the given service as \
comma-separated values (CSV)."))
                   (action
                    'clear
                    (lambda (channel)
                      (put-message channel 'clear))
                    (l10n "Clear previously-collected monitoring \
statistics.")))))))
