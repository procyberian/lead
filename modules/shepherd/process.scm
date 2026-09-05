;; process.scm -- Processes.
;; Copyright (C) 2013-2026 Ludovic Courtès <ludo@gnu.org>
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

(define-module (shepherd process)
  #:use-module ((shepherd comm)
                #:select (define-record-type-serializer))
  #:autoload   (shepherd support) (let-loop catch-system-error)
  #:use-module (srfi srfi-9)
  #:autoload   (rnrs io ports) (get-string-all)
  #:use-module (ice-9 match)
  #:autoload   (ice-9 rdelim) (read-line)
  #:export (process
            process?
            pid->process
            process-id
            process-command
            pseudo-process?

            process-statistics
            process-statistics?
            process-statistics-id
            process-statistics-virtual-memory-size
            process-statistics-virtual-memory-peak
            process-statistics-resident-set-size))

;;; Commentary:
;;;
;;; This module provides tools to represent processes and to get information
;;; about them, primarily using Linux- and Hurd-specific interfaces such as
;;; procfs.
;;;
;;; Code:

;; A process, as started by 'make-forkexec-constructor'.
(define-record-type <process>
  (process id command)
  process?
  (id      process-id)                            ;integer
  (command process-initial-command))              ;list of strings | #f

(define (pid->process pid)
  "Return a @code{<process>} record for @var{pid}."
  ;; PID is typically the result of a 'fork+exec-command' call.  There's a
  ;; possibility that that process has not called 'exec' yet, so reading
  ;; /proc/PID/cmdline right now would give the wrong result (the command line
  ;; of the parent process).  Instead, set the command to #f to delay /proc
  ;; access.
  (process pid #f))

(define (pid-command-line pid)
  "Return the command line of @var{pid} as a list of strings, or the empty list
if it could not be obtained."
  (catch 'system-error
    (lambda ()
      (call-with-input-file (string-append "/proc/"
                                           (number->string pid)
                                           "/cmdline")
        (lambda (port)
          (string-tokenize (get-string-all port)
                           (char-set-complement (char-set #\nul))))))
    (const '())))

(define (process-command process)
  "Return the command @var{process} is running."
  (or (process-initial-command process)
      (pid-command-line (process-id process))))

(define-record-type-serializer (process->sexp (process <process>))
  ;; Serialize all of PROCESS so clients can display more info.
  `(process (version 0)
            (id ,(process-id process))
            (command ,(process-command process))))


;;;
;;; Helpers.
;;;

(define (linux-process-flags pid)
  "Return the process flags of @var{pid} (or'd @code{PF_} constants), assuming
the Linux /proc file system is mounted; raise a @code{system-error} exception
otherwise."
  (call-with-input-file (string-append "/proc/" (number->string pid)
                                       "/stat")
    (lambda (port)
      (define line
        (get-string-all port))

      ;; Parse like systemd's 'is_kernel_thread' function.
      (let ((offset (string-index line #\))))     ;offset past 'tcomm' field
        (match (and offset
                    (string-tokenize (string-drop line (+ offset 1))))
          ((state ppid pgrp sid tty-nr tty-pgrp flags . _)
           (or (string->number flags) 0))
          (_
           0))))))

;; Per-process flag defined in <linux/sched.h>.
(define PF_KTHREAD #x00200000)                    ;I am a kernel thread

(define (linux-kernel-thread? pid)
  "Return true if @var{pid} is a Linux kernel thread."
  (= PF_KTHREAD (logand (linux-process-flags pid) PF_KTHREAD)))

(define pseudo-process?
  (if (string-contains %host-type "linux")
      (lambda (pid)
        "Return true if @var{pid} denotes a \"pseudo-process\" such as a Linux
kernel thread rather than a \"regular\" process.  A pseudo-process is one that
may never terminate, even after sending it SIGKILL---e.g., kthreadd on Linux."
        (catch 'system-error
          (lambda ()
            (linux-kernel-thread? pid))
          (const #f)))
      (const #f)))


;;;
;;; Memory usage.
;;;

(define-record-type <process-statistics>
  (%process-statistics pid vm-size vm-peak resident-size)
  process-statistics?
  (pid               process-statistics-id)
  (vm-size           process-statistics-virtual-memory-size)
  (vm-peak           process-statistics-virtual-memory-peak)
  (resident-size     process-statistics-resident-set-size))

(define (size->bytes str)
  (and (string-suffix? " kB" str)
       (* 1024 (string->number (string-drop-right str 3)))))

(define-syntax define-statistics-gathering
  (syntax-rules ()
    "Define @code{name} as a procedure that parses @file{/proc/PID/status} and
returns a @code{process-statistics} record or @code{#f} if that information is
unavailable."
    ((_ name (field binding str->value) ...)
     (define (name pid)
       (define not-colon
         (char-set-complement (char-set #\:)))

       (catch-system-error
        (call-with-input-file (string-append "/proc/" (number->string pid)
                                             "/status")
          (lambda (port)
            (let-loop loop ((binding #f) ...)
              (match (read-line port)
                ((? eof-object?)
                 ;; FreeBSD provides /proc/PID/status but its contents are
                 ;; very different, leading all the fields to be false.
                 ;; Return #f in this case.
                 (and binding ...
                      (%process-statistics binding ...)))
                (line
                 (match (string-tokenize line not-colon)
                   ((field str)
                    (loop (binding (str->value (string-trim str)))))
                   ...
                   (_
                    (loop)))))))))))))

;; This set of /proc/PID/status fields is known to be provided by procfs on
;; both Linux and the Hurd.
(define-statistics-gathering process-statistics
  ("Pid"    pid     string->number)
  ("VmSize" vm-size size->bytes)
  ("VmPeak" vm-peak size->bytes)
  ("VmRSS"  vm-rss  size->bytes))

;; TODO: Complete with CPU usage info from getrusage(2).
