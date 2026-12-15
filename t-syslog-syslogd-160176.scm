#!/usr/bin/guile-3.0 --no-auto-compile
!#
(use-modules (rnrs bytevectors)
             (rnrs bytevectors gnu)
             (ice-9 match))

(setvbuf (current-output-port) 'line)
(setvbuf (current-error-port) 'line)

(format #t "starting syslogd~%")
(let ((socket (socket AF_UNIX SOCK_DGRAM 0))
      (buffer (make-bytevector 1024)))
  (bind socket AF_UNIX "/home/hwpplayer1/Public/dynacore.tr/PSD/lead/t-syslog-socket-160176" 10)
  (format #t "listening to syslogd incoming messages~%")

  (call-with-output-file "/home/hwpplayer1/Public/dynacore.tr/PSD/lead/t-syslog-file-160176.log"
    (lambda (port)
      (setvbuf port 'line)

      ;; Mimic a syslogd that processes incoming messages more slowly
      ;; than the incoming throughput.  In the lead process, this
      ;; leads write(2) calls to syslog to return EAGAIN.
      ;; See <https://issues.guix.gnu.org/76315>.
      (let loop ()
	(match (recvfrom! socket buffer)
	  ((bytes . _)
           (let ((str (utf8->string (bytevector-slice buffer 0 bytes))))
  	     (format #t "syslog: ~a" str)
	     (display str port))))
	(usleep 500000)
	(loop)))))
