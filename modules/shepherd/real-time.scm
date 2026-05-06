;; real-time.scm -- Waiting for real-time clock events.
;; Copyright (C) 2026 Ludovic Courtès <ludo@gnu.org>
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
  #:use-module (fibers)
  #:use-module (fibers channels)
  #:use-module (fibers io-wakeup)
  #:use-module (fibers operations)
  #:use-module (ice-9 match)
  #:export (get-message/real-time-timeout))

;;; Comment:
;;;
;;; This module provides facilities to wait for real-time clock events.  It
;;; allows timer code to react to real-time clock jumps ('sleep-operation' in
;;; Fibers works on a monotonic clock and is thus oblivious to these changes).
;;;
;;; Code:

;; TODO: Add an implementation that does not rely on timerfd.

(define* (get-message/real-time-timeout channel seconds
                                        #:key
                                        (timeout-value 'timeout)
                                        (rtc-jump-value 'rtc-jump))
  "Receive a message from @var{channel} and return it, or, if the message hasn't
arrived before @var{timeout} seconds, return @var{timeout-value}; return
@var{rtc-jump-value} if the real-time clock jumped forward (for instance
because the system hibernated) or backward (for instance because the system
time was changed)."
  (let* ((timer (let ((port (open-timer-port CLOCK_REALTIME)))
                  (set-timer-expiry port seconds)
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
