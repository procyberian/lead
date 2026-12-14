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
  #:autoload   (shepherd system) (virtual-memory-page-size
                                  scheduler-tick-frequency)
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
            ;; process-statistics-flags not exported (Linux-specific)
            process-statistics-group-id
            process-statistics-virtual-memory-size
            process-statistics-resident-set-size
            process-statistics-user-time
            process-statistics-user-time/children
            process-statistics-system-time
            process-statistics-system-time/children
            process-statistics-cpu-time
            process-statistics-cpu-time/children))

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

(define-record-type <process-statistics>
  (%process-statistics pid flags pgrp vm-size resident-size
                       user-time user-time/children
                       system-time system-time/children)
  process-statistics?
  (pid                  process-statistics-id)
  (flags                process-statistics-flags)
  (pgrp                 process-statistics-group-id)
  (vm-size              process-statistics-virtual-memory-size)
  (resident-size        process-statistics-resident-set-size)
  (user-time            process-statistics-user-time)
  (user-time/children   process-statistics-user-time/children)
  (system-time          process-statistics-system-time)
  (system-time/children process-statistics-system-time/children))

(define (process-statistics-cpu-time stats)
  "Return the total CPU time in seconds recorded in @var{stats}, the sum of
the system and user times."
  (+ (process-statistics-user-time stats)
     (process-statistics-system-time stats)))

(define (process-statistics-cpu-time/children stats)
  "Return the total CPU time (the sum of the system and user times, in seconds)
recorded in @var{stats} for the process and all its children."
  (+ (process-statistics-user-time/children stats)
     (process-statistics-system-time/children stats)))

(define (linux-process-statistics pid)
  "Return a <process-statistics> record containing statistics about the
resource usage of process @var{pid}, as well as extra info about the process.
Information is collected from Linux-style @file{/proc/@var{pid}/stat}."
  (define (jiffies->seconds str)
    (and=> (string->number str)
           (lambda (jiffies)
             (/ jiffies (scheduler-tick-frequency) 1.))))

  (call-with-input-file (string-append "/proc/" (number->string pid)
                                       "/stat")
    (lambda (port)
      (define line
        (get-string-all port))

      (let ((offset (string-index line #\))))     ;offset past 'tcomm' field
        (match (and offset
                    (string-tokenize (string-drop line (+ offset 1))))
          ((state ppid pgrp sid tty-nr tty-pgrp flags
                  minor-faults minor-faults/children
                  major-faults major-faults/children
                  user-time system-time
                  user-time/children system-time/children
                  priority nice threads _
                  start-time virtual-memory-size rss . _)
           (%process-statistics pid
                                (or (string->number flags) 0)
                                (string->number pgrp)
                                (string->number virtual-memory-size)
                                (and=> (string->number rss)
                                       (lambda (pages)
                                         (* pages (virtual-memory-page-size))))
                                (jiffies->seconds user-time)
                                (jiffies->seconds user-time/children)
                                (jiffies->seconds system-time)
                                (jiffies->seconds system-time/children)))
          (_
           #f))))))

(define (process-statistics pid)
  "Return a @code{process-statistics} containing statistics about the resource
usage of process @var{pid}, or @code{#f} if that information is unavailable."
  ;; The /proc/PID/stat interface is available both on Linux and on the Hurd,
  ;; provided /proc is mounted.
  (catch-system-error (linux-process-statistics pid)))

(define (linux-process-flags pid)
  "Return the process flags of @var{pid} (or'd @code{PF_} constants), assuming
the Linux /proc file system is mounted; raise a @code{system-error} exception
otherwise."
  ;; Parse like systemd's 'is_kernel_thread' function.
  (or (and=> (process-statistics pid) process-statistics-flags)
      0))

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
