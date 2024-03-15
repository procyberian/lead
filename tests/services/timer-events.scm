;; GNU Shepherd --- Test timer service.
;; Copyright © 2024 Ludovic Courtès <ludo@gnu.org>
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
;; along with the GNU Shepherd.  If not, see <http://www.gnu.org/licenses/>.

(define-module (test-timer)
  #:use-module (shepherd service timer)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-19)
  #:use-module (srfi srfi-64))

(test-begin "timer")

(test-equal "next-calendar-event, leap year"
  (make-date 0 0 00 12 29 02 2024 3600)
  (next-calendar-event (calendar-event #:hours '(12) #:minutes '(0))
                       (make-date 123456789 42 44 12 28 02 2024 3600)))

(test-equal "next-calendar-event, non-leap year"
  (make-date 0 0 00 12 01 03 2023 3600)
  (next-calendar-event (calendar-event #:hours '(12) #:minutes '(0))
                       (make-date 123456789 42 44 12 28 02 2023 3600)))

(test-equal "next-calendar-event, same day"
  (make-date 0 0 42 12 28 02 2024 3600)
  (next-calendar-event (calendar-event #:hours '(12) #:minutes '(42))
                       (make-date 123456789 42 09 12 28 02 2024 3600)))

(test-equal "next-calendar-event, days of week"
  `(,(make-date 0 0 30 12 02 03 2024 3600)
    ,(make-date 0 0 30 18 02 03 2024 3600)
    ,@(append-map (lambda (day)
                    (list (make-date 0 0 30 06 day 03 2024 3600)
                          (make-date 0 0 30 12 day 03 2024 3600)
                          (make-date 0 0 30 18 day 03 2024 3600)))
                  '(03 06 09)))
  ;;      March 2024
  ;; Su Mo Tu We Th Fr Sa
  ;;                 1  2
  ;;  3  4  5  6  7  8  9
  ;; 10 11 12 13 14 15 16
  ;; 17 18 19 20 21 22 23
  ;; 24 25 26 27 28 29 30
  ;; 31
  (let ((event (calendar-event #:hours '(6 12 18)
                               #:minutes '(30)
                               ;; Sunday, Wednesday, Saturday
                               #:days-of-week '(0 3 6))))
    (let loop ((date (make-date 123456789 42 09 12
                                ;; Start on Saturday, March 2nd.
                                02 03 2024 3600))
               (n 0)
               (result '()))
      (if (< n 11)
          (let ((date (next-calendar-event event date)))
            (loop date (+ 1 n) (cons date result)))
          (reverse result)))))

(test-equal "next-calendar-event, once everyday"
  (append (map (lambda (day)
                 (make-date 0 0 14 17 day 03 2024 3600))
               (iota 31 1))
          (map (lambda (day)
                 (make-date 0 0 14 17 day 04 2024 3600))
               (iota 14 1)))
  (let ((event (calendar-event #:hours '(17)
                               #:minutes '(14))))
    (let loop ((date (make-date 123456789 42 09 12
                                01 03 2024 3600))
               (n 0)
               (result '()))
      (if (< n (+ 31 14))
          (let ((date (next-calendar-event event date)))
            (loop date (+ 1 n) (cons date result)))
          (reverse result)))))

(test-end "timer")
