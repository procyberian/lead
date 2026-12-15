#!/usr/bin/guile-3.0 --no-auto-compile
!#
(use-modules (ice-9 format))

(display "starting logger\n")

;; Log messages as fast as possible to saturate the kernel's
;; buffers for the syslog socket.
(let loop ((i 500))
  (format #t "~3a ~a~%" i (make-string 100 #\a))
  (unless (zero? i)
    (loop (- i 1))))
