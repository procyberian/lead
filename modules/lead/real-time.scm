;; real-time.scm -- Waiting for real-time clock events.
;; Copyright (C) 2026 Ludovic Courtès <ludo@gnu.org>
;; Copyright (C) 2026 Chad House <chadh@pobox.com>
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

(define-module (shepherd real-time)
  #:use-module (shepherd system)
  #:use-module ((shepherd support) #:select (local-output l10n))
  #:use-module (fibers)
  #:use-module (fibers channels)
  #:use-module (fibers io-wakeup)
  #:use-module (fibers operations)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-19)
  #:use-module (srfi srfi-71)
  #:use-module (ice-9 match)
  #:use-module (ice-9 atomic)
  #:export (get-message/real-time-timeout))

;;; Comment:
;;;
;;; This module provides facilities to wait for real-time clock events.  It
;;; allows timer code to react to real-time clock jumps ('sleep-operation' in
;;; Fibers works on a monotonic clock and is thus oblivious to these changes).
;;;
;;; Code:

(define* (get-message/real-time-timeout/timerfd
          channel date
          #:key
          (timeout-value 'timeout)
          (rtc-jump-value 'rtc-jump))
  "Receive a message from @var{channel} and return it, or, if the message hasn't
arrived before @var{date} (a SRFI-19 date), return @var{timeout-value}; return
@var{rtc-jump-value} if the real-time clock jumped forward (for instance
because the system hibernated) or backward (for instance because the system
time was changed)."
  (let* ((timer (let ((port (open-timer-port CLOCK_REALTIME)))
                  (set-timer-expiry port (time-second (date->time-utc date))
                                    (logior TFD_TIMER_CANCEL_ON_SET
                                            TFD_TIMER_ABSTIME))
                  port))
         (result
          (perform-operation
           (choice-operation (get-operation channel)
                             (wrap-operation
                              (wait-until-port-readable-operation timer)
                              (lambda ()
                                (match (wait-for-timer-expiry timer)
                                  ('canceled rtc-jump-value)
                                  (_ timeout-value))))))))
    (close-port timer)
    result))


;;;
;;; Implementations for systems without timerfd.
;;;

(define %default-timer-period
  ;; Default timer period in seconds.  Can be overridden by setting the
  ;; 'SHEPHERD_TIMER_PERIOD' environment variable.
  60)

(define %timer-period
  (match (getenv "SHEPHERD_TIMER_PERIOD")
    (#f %default-timer-period)
    (s (string->number s))))

(define (truncate-time seconds)
  "Return the time @var{seconds} truncated to the timer period."
  (* %timer-period (quotient seconds %timer-period)))

(define *clock-channel* (make-atomic-box #f))

(define (clock-channel)
  (or (atomic-box-ref *clock-channel*)
      (let ((channel (make-channel)))
        (cond
         ((atomic-box-compare-and-swap! *clock-channel* #f channel))
         (else
          (spawn-fiber (clock-controller channel))
          (spawn-fiber (clock-ticker channel))
          channel)))))

(define (clock-controller channel)
  "Return a thunk, a \"clock controller\".  The thunk reads messages from
@var{channel} to arm and disarm timers for other channels."
  (define (notify expired now)
    (for-each (match-lambda
                ((channel . expiry)
                 (spawn-fiber
                  (lambda ()
                    (put-message channel
                                 ;; Since this is imprecise, do not consider
                                 ;; it an RTC jump when we're late by just one
                                 ;; timer period.
                                 (if (< expiry (- now %timer-period))
                                     'rtc-jump
                                     'timeout))))))
              expired))
  (lambda ()
    (let loop ((timers '()))
      (match (get-message channel)
        (('tick now)
         (let ((expired remaining (partition (match-lambda
                                               ((_ . expiry)
                                                (<= expiry now)))
                                             timers)))
           (notify expired now)
           (loop remaining)))
        (('set channel expiry)
         (loop (alist-cons channel (truncate-time expiry)
                           (alist-delete channel timers eq?))))
        (('clear channel)
         (loop (alist-delete channel timers eq?)))))))

(define (clock-ticker channel)
  "Return a procedure that controls the passage of time by periodically (on a
monotonic clock) sending a tick on @var{channel} to check the value of the
real-time clock."
  (define current-seconds (@ (guile) current-time))
  (define (time-until-next-tick)
    (match (gettimeofday)
      ((secs . usecs)
       (- (truncate-time (+ secs %timer-period))
          (+ secs (/ usecs 1e6))))))
  (lambda ()
    (let loop ()
      (sleep (time-until-next-tick))
      (put-message channel `(tick ,(truncate-time (current-seconds))))
      (loop))))

(define (set-channel-timeout channel expiry)
  "Schedule a timeout to be delivered to @var{channel} at @var{expiry},
a time in seconds since the epoch; repeated calls will replace any existing
timeout scheduled for the channel.

The channel will be sent the value @code{timeout}, or @code{rtc-jump}
if the scheduled time was missed (e.g., if the system was suspended)."
  (put-message (clock-channel) `(set ,channel ,expiry)))

(define (clear-channel-timeout channel)
  "Clear the timeout (if any) scheduled for @var{channel}."
  (put-message (clock-channel) `(clear ,channel)))

(define* (get-message/real-time-timeout/no-timerfd
          channel date
          #:key
          (timeout-value 'timeout)
          (rtc-jump-value 'rtc-jump))
  "Receive a message from @var{channel} and return it, or, if the message hasn't
arrived before @var{date} (a SRFI-19 date), return @var{timeout-value}; return
@var{rtc-jump-value} if the real-time clock jumped forward (for instance
because the system hibernated) or backward (for instance because the system
time was changed)."
  (let* ((timer (let ((channel (make-channel))
                      (expiry (time-second (date->time-utc date))))
                  (set-channel-timeout channel expiry)
                  channel))
         (result
          (perform-operation
           (choice-operation (get-operation channel)
                             (wrap-operation (get-operation timer)
                                             (match-lambda
                                               ('timeout timeout-value)
                                               (_ rtc-jump-value)))))))
    (clear-channel-timeout timer)
    result))


;;;
;;; Public interface.
;;;

(define get-message/real-time-timeout
  (if (and (timerfd-supported?)
           (match (getenv "SHEPHERD_DISABLE_TIMERFD")
             ((or #f "0" "no")
              #t)
             (_
              #f)))
      get-message/real-time-timeout/timerfd
      (begin
        (local-output (l10n "Not using timerfd support."))
        get-message/real-time-timeout/no-timerfd)))
