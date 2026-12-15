;; lead.scm -- The daemon lead.
;; Copyright (C) 2013-2014, 2016, 2018-2020, 2022-2026 Ludovic Courtès <ludo@gnu.org>
;; Copyright (C) 2002, 2003 Wolfgang Jährling <wolfgang@pro-linux.de>
;; Copyright (C) 2018 Carlo Zancanaro <carlo@zancanaro.id.au>
;; Copyright (C) 2018 Danny Milosavljevic <dannym@scratchpost.org>
;;
;; This file is part of the PSD Lead.
;;
;; The PSD Lead is free software; you can redistribute it and/or modify it
;; under the terms of the GNU General Public License as published by
;; the Free Software Foundation; either version 3 of the License, or (at
;; your option) any later version.
;;
;; The PSD Lead is distributed in the hope that it will be useful, but
;; WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with the PSD Lead.  If not, see <https://www.gnu.org/licenses/>.

(define-module (lead)
  #:use-module ((fibers)
                #:hide (sleep))                   ;avoid Guile warning
  #:use-module (ice-9 match)
  #:use-module (ice-9 format)
  #:use-module (ice-9 rdelim)   ;; Line-based I/O.
  #:use-module ((ice-9 textual-ports) #:select (put-char))
  #:use-module ((ice-9 threads) #:select (all-threads))
  #:use-module (srfi srfi-1)    ;; List library.
  #:use-module (srfi srfi-26)
  #:use-module (srfi srfi-34)
  #:use-module (srfi srfi-35)
  #:use-module (lead config)
  #:use-module (lead support)
  #:use-module (lead service)
  #:autoload   (lead selinux) (initialize-selinux
                                   selinux-executable-context
                                   set-selinux-current-context)
  #:use-module (lead system)
  #:use-module (lead args)
  #:use-module (lead comm)
  #:autoload   (lead logger) (spawn-service-file-logger
                                  spawn-service-system-logger)
  #:autoload   (ice-9 soft-ports) (make-soft-port)
  #:autoload   (ice-9 binary-ports) (put-u8 get-u8)
  #:autoload   (fibers operations) (choice-operation
                                    perform-operation
                                    wrap-operation)
  #:autoload   (fibers io-wakeup) (wait-until-port-readable-operation)
  #:autoload   (fibers timers) (sleep-operation)
  #:export (main))


(define sleep (@ (fibers) sleep))

(define* (call-with-server-socket file-name proc #:key dry-run?)
  "Call PROC, passing it a listening socket at FILE-NAME and deleting the
socket file at FILE-NAME upon exit of PROC.  Return the values of PROC.
When DRY-RUN? is true, no socket is actually opened."
  (define (for-good)
    (let ((sock (catch 'system-error
                  (lambda ()
                    (or (open-server-socket file-name
                                            #:false-if-in-use?
                                            (not (= 1 (getpid))))
                        (begin
                          ;; Refuse to start when another lead is already
                          ;; listening on FILE-NAME.
                          (report-error (l10n "lead instance already \
listening on '~a'")
                                        file-name)
                          (exit 1))))
                  (lambda args
                    (match args
                      ((key proc . _)
                       (report-error (l10n "while opening socket '~a': ~a: ~a")
                                     file-name proc
                                     (strerror (system-error-errno args)))
                       (exit 1)))))))
      (catch #t
        (lambda ()
          (proc sock))
        (lambda args
          (close sock)
          (apply throw args)))))

  (if dry-run?
      (proc #f)
      (for-good)))

(define (maybe-signal-port signals)
  "Return a signal port for SIGNALS, using 'signalfd' on GNU/Linux, or #f if
that is not supported."
  ;; Honor this environment variable for testing purposes: it lets us emulate
  ;; the behavior on non-Linux systems.
  (match (getenv "LEAD_DISABLE_SIGNALFD")
    ((or #f "0" "no")
     (catch 'system-error
       (lambda ()
         (let ((port (signalfd -1 signals (logior SFD_CLOEXEC SFD_NONBLOCK))))
           ;; As per the signalfd(2) man page, block SIGNALS.  The tricky bit is
           ;; that SIGNALS must be blocked for all the threads; new threads will
           ;; inherit the signal mask, but we must ensure that neither Guile's
           ;; signal delivery thread nor its finalization thread are already
           ;; running, because if they do, they are not blocking SIGNALS.  The
           ;; signal delivery thread is started on the first call to 'sigaction'
           ;; so we arrange to not call 'sigaction' beforehand; as for the
           ;; finalization thread, use 'without-automatic-finalization' to
           ;; temporarily stop it.
           (without-automatic-finalization
            (let ((count (length (all-threads))))
              (if (= 1 count)
                  (begin
                    (block-signals signals)
                    port)
                  (begin
                    (local-output (l10n "warning: \
already ~a threads running, disabling 'signalfd' support")
                                  count)
                    (close-port port)
                    #f))))))
       (lambda args
         (if (= ENOSYS (system-error-errno args))
             (begin
               (local-output
                (l10n "System lacks support for 'signalfd'; \
using fallback mechanism."))
               #f)
             (apply throw args)))))
    (_
     (local-output (l10n "Support for 'signalfd' is disabled."))
     #f)))

(define (handle-SIGINT)
  "Handle SIGINT by stopping the Lead, which means rebooting if we're PID 1."
  ;; Since 'stop' is synchronous and may block until SIGCHLD has been received
  ;; for the process it's waiting for, call it in a separate fiber so that
  ;; signals are still being processed in the meantime.
  (spawn-fiber
   (lambda ()
     (catch 'quit
       (lambda ()
         (stop-service root-service))
       quit-exception-handler))))

(define (signal-handler signal)
  "Return the signal handler for SIGNAL."
  (cond ((= signal SIGCHLD)
         (lambda _ (handle-SIGCHLD)))
        ((= signal SIGINT)
         (lambda _ (handle-SIGINT)))
        ((memv signal (list SIGTERM SIGHUP))
         (lambda _ (handle-SIGINT)))
        (else
         (const #f))))

(define (handle-signal-port port)
  "Read from PORT, a signalfd port, and handle the signal accordingly."
  (let ((signal (consume-signalfd-siginfo port)))
    ((signal-handler signal))))


(define (configuration-file-loader file)
  "Return a thunk that loads @var{file}, the user's configuration file, and
returns #t on success and #f on failure."
  (define (failure)
    (report-error
     (l10n "~s: exception thrown while loading configuration file~%")
     file)
    #f)

  (define (handle-key-and-args-exception key args)
    (local-output
     (l10n "While loading configuration file '~a': ~s")
     file
     (string-trim-right
      (call-with-output-string
        (lambda (port)
          (print-exception port #f key args))))))

  (lambda ()
    (guard (c ((action-runtime-error? c)
               (local-output (l10n "action '~a' on service '~a' failed: ~s")
                             (action-runtime-error-action c)
                             (service-canonical-name
                              (action-runtime-error-service c))
                             (cons (action-runtime-error-key c)
                                   (action-runtime-error-arguments c)))
               (failure))
              ((exception-with-kind-and-args? c)
               (handle-key-and-args-exception
                (exception-kind c) (exception-args c))
               (failure))
              ((message-condition? c)
               (local-output
                (l10n "Error while loading configuration file '~a': ~a")
                file (condition-message c))
               (failure))
              (else
               (local-output (l10n "Uncaught exception while loading \
configuration file '~a': ~s")
                             file c)
               (failure)))
      (load-in-user-module file)
      (local-output (l10n "Configuration successfully loaded from '~a'.")
                    file)
      #t)))

(define (get-u8/timeout port timeout)
  "Read a byte from @var{port}; return that byte, or the EOF object, or
@code{'timeout} if @var{timeout} has expired and nothing was read."
  (perform-operation
   (choice-operation (wrap-operation (wait-until-port-readable-operation port)
                                     (lambda ()
                                       (get-u8 port)))
                     (wrap-operation (sleep-operation timeout)
                                     (const 'timeout)))))

(define (socket-monitor socket-file on-deletion)
  "Return a thunk that monitors @var{socket-file} and calls @var{on-deletion},
a thunk, if and when it is deleted.  Exit if the @var{on-deletion} call throws
to 'quit."
  (lambda ()
    (catch 'quit
      (lambda ()
        (let loop ()
          (wait-for-file-deletion socket-file)
          (on-deletion)
          (loop)))
      quit-exception-handler)))

(define* (run-daemon #:key (config-file (default-config-file))
                     socket-file socket pid-file signal-port poll-services?)
  (define (signal-thunk signal-port)
    ;; Thunk that waits for signals (particularly SIGCHLD) and handles them.
    (if signal-port
        (lambda ()
          (let loop ()
            (handle-signal-port signal-port)
            (loop)))
        ;; When not using signalfd(2), register a signal handler.  The handler
        ;; cannot safely send a message to, say, the process monitor, because
        ;; handlers run as "asyncs", which may be called anytime, including
        ;; possibly when the message recipient's fiber was active, leading to
        ;; a deadlock.  To address that, the handler writes to a "self pipe";
        ;; a fiber reads from the pipe and invokes the actual handler from
        ;; there.
        (match (pipe (logior O_NONBLOCK O_CLOEXEC))
          ((input . output)
           (setvbuf input 'none)
           (setvbuf output 'none)
           (let ((handler (lambda (signal)
                            (put-u8 output signal))))
             (for-each (lambda (signal)
                         (sigaction signal handler SA_NOCLDSTOP))
                       %precious-signals)
             (lambda ()
               ;; There's a time window before blocking on 'epoll_wait' during
               ;; which a handler async can be queued but not executed.  Work
               ;; around it by exiting Fibers' 'epoll_wait' call periodically.
               ;;
               ;; TODO: Avoid this race condition by having Fibers use
               ;; 'epoll_waitp' or 'pselect' and run asyncs before blocking.
               (let loop ()
                 (match (get-u8/timeout input (if poll-services? 0.5 30))
                   ('timeout
                    (when poll-services?
                      (check-for-dead-services)))
                   (signal
                    ((signal-handler signal))))
                 (loop))))))))

  (define (serve socket)
    ;; Return a thunk that processes incoming connections on SOCKET.
    (let next-client ()
      (match (accept socket (logior SOCK_NONBLOCK SOCK_CLOEXEC))
        ((client . address)
         (setvbuf client 'block 1024)
         (set-port-encoding! client "UTF-8")
         (set-port-conversion-strategy! client 'error)
         (spawn-fiber
          (lambda ()
            (process-connection client)))
         (next-client))
        (_ #f))))

  (define on-socket-deletion
    ;; Thunk called upon deletion of SOCKET-FILE.
    (if (= 1 (getpid))
        (lambda ()
          ;; For PID 1, try hard to recreate the socket.
          (local-output (l10n "Socket '~a' deleted; spawning new server.")
                        socket-file)
          (close-port socket)
          (catch 'system-error
            (lambda ()
              (call-with-server-socket
               socket-file
               (lambda (socket)
                 (spawn-fiber (lambda ()
                                (serve socket))))))
            (lambda args
              (local-output (l10n "Failed to bind '~a': ~a.")
                            socket-file (strerror (system-error-errno args)))
              (stop-service root-service))))
        (lambda ()
          (local-output (l10n "Socket '~a' deleted; stopping.") socket-file)
          (close-port socket)
          (stop-service root-service))))

  ;; We might have file descriptors inherited from our parent, as well as file
  ;; descriptors wrongfully opened by Guile or Fibers (see
  ;; <https://bugs.gnu.org/57567> and
  ;; <https://codeberg.org/guile/fibers/commit/1f834cb81126dea2fd47d3d7ebb2d21f798a3c8b>);
  ;; mark them all as FD_CLOEXEC so child processes do not inherit them.
  (mark-as-close-on-exec)

  (when signal-port
    ;; When the 'daemonize' action is invoked, open a new signal port in the
    ;; child process and spawn a new fiber reading it.  This required because
    ;; after fork(2), epoll_wait(2), which is used by Fibers, does not signal
    ;; that the signal FD is ready for reading--see the signalfd(2) man page.
    (add-hook! %post-daemonize-hook
               (lambda ()
                 (local-output (l10n "Restarting signal handler."))
                 (close-port signal-port)
                 (spawn-fiber
                  (essential-task-thunk
                   'signal-handler
                   (signal-thunk (maybe-signal-port %precious-signals)))))))

  ;; Spawn a signal handling fiber.
  (spawn-fiber
   (essential-task-thunk 'signal-handler
                         (signal-thunk signal-port)))

  ;; Load CONFIG-FILE in another fiber.  If loading fails, report it but keep
  ;; going: the user can use 'herd load root' with a new config file if
  ;; needed.
  (spawn-fiber (configuration-file-loader config-file))

  ;; Ignore SIGPIPE so that we don't die if a client closes the connection
  ;; prematurely.
  (sigaction SIGPIPE SIG_IGN)

  ;; Possibly write out our PID, which means we're ready to accept
  ;; connections.
  (match pid-file
    ((? string? file)
     (with-atomic-file-output pid-file
       (cute display (getpid) <>)))
    (#t (display (getpid)))
    (_  #t))

  (check-argument-types (string? socket-file)
                        (port? socket))
  (spawn-fiber (socket-monitor socket-file on-socket-deletion))

  (serve socket))

;; In Guile 3.0.x, 'call-with-input-file' & co. do not open their files as
;; O_CLOEXEC.  The two procedures below address that.

(define* (call-with-input-file/close-on-exec file proc
                                             #:key
                                             guess-encoding
                                             encoding binary)
  "Like @code{call-with-input-file}, but always open files as close-on-exec."
  ;; Note: 'open-file' supports the "e" flag for O_CLOEXEC, but only since
  ;; 3.0.9, hence the use of 'open'.
  (call-with-port (open file (logior O_RDONLY O_CLOEXEC))
    (lambda (port)
      (cond (binary (set-port-encoding! port #f))
            (encoding (set-port-encoding! port encoding))
            (guess-encoding (set-port-encoding! port (file-encoding port))))
      (proc port))))

(define* (call-with-output-file/close-on-exec file proc
                                              #:key encoding binary)
  "Like @code{call-with-output-file}, but always open files as close-on-exec."
  (call-with-port (open file (logior O_WRONLY O_CREAT O_CLOEXEC))
    (lambda (port)
      (cond (binary (set-port-encoding! port #f))
            (encoding (set-port-encoding! port encoding)))
      (proc port))))

(define-syntax replace-core-bindings!
  (syntax-rules (<>)
    "Replace the given core bindings in the current process, restoring them upon
fork in the child process."
    ((_ () <> ((binding value) ...))
     (let ((real-primitive-fork primitive-fork))
       (set! primitive-fork
             (lambda* (#:key preserve-replacement-bindings?)
               ;; Like 'primitive-fork', but restore the original core Guile
               ;; bindings in the child process, unless
               ;; PRESERVE-REPLACEMENT-BINDINGS? is true.
               (let ((result (real-primitive-fork)))
                 (when (and (zero? result)
                            (not preserve-replacement-bindings?))
                   (set! binding value)
                   ...
                   (set! primitive-fork real-primitive-fork))
                 result)))))
    ((_ ((binding value) rest ...) <> (saved-bindings ...))
     (let ((real binding))
       (set! binding value)
       (replace-core-bindings! (rest ...) <>
                               ((binding real) saved-bindings ...))))
    ((_ (binding value) ...)
     (replace-core-bindings! ((binding value) ...) <> ()))))

(define (fibers-version)
  "Return the version of Fibers being used."
  ;; The '%fibers-version' variable was introduced in 1.4.0, hence this check.
  (let ((fibers (resolve-interface '(fibers))))
    (if (module-defined? fibers '%fibers-version)
        (module-ref fibers '%fibers-version)
        "< 1.4")))


;; Main program.
(define (initialize-selinux-for-pid-1 init-context)
  "Initialize SELinux and, after loading a policy, enter INIT-CONTEXT or the
context computed by policy for Lead's executable."
  (unless (= 1 (getpid))
    (report-error (l10n "--selinux is only valid when running as PID 1"))
    (exit 1))

  (match (initialize-selinux)
    ('unavailable
     (report-error (l10n "SELinux requested but libselinux is unavailable"))
     (exit 1))
    ('loaded
     (let* ((executable
             (and (not init-context)
                  (catch 'system-error
                    (lambda () (readlink "/proc/self/exe"))
                    (const #f))))
            (context
             (or init-context
                 (and executable
                      (selinux-executable-context executable)))))
       (if context
           (set-selinux-current-context context)
           (begin
             (report-error
              (l10n "cannot determine SELinux context for PID 1"))
             (exit 1)))))
    ;; When a policy was active before this invocation and loading the
    ;; real-root policy failed, keep running under that old policy.
    ('old-policy #t)
    ('disabled #t)))

(define (main . args)
  (define poll-services?
    ;; Do we need polling to find out whether services died?
    (and (not (= 1 (getpid)))                     ;if we're pid 1, we don't
         (catch 'system-error
           (lambda ()
             ;; Register for orphaned processes to be reparented onto us when
             ;; their original parent dies. This lets us handle SIGCHLD from
             ;; daemon processes that would otherwise have been reparented
             ;; under pid 1. Obviously this is unnecessary when we are pid 1.
             (prctl PR_SET_CHILD_SUBREAPER 1)
             #f)                                  ;don't poll
           (lambda args
             ;; We fall back to polling for services on systems that don't
             ;; support prctl/PR_SET_CHILD_SUBREAPER.
             (let ((errno (system-error-errno args)))
               (or (= ENOSYS errno)        ;prctl unavailable
                   (= EINVAL errno)        ;PR_SET_CHILD_SUBREAPER unavailable
                   (apply throw args)))))))

  (define (open-signal-port)
    ;; Attempt to create a "signal port" via 'signalfd'.  This must be called
    ;; before the 'sigaction' procedure is called, because 'sigaction' spawns
    ;; the signal thread.
    (maybe-signal-port %precious-signals))

  (define (open-log-pipe)
    ;; Pipe used to send output to the logger of the 'root' service.
    (match (pipe (logior O_NONBLOCK O_CLOEXEC))
      ((input . output)
       (let ((init! (lambda (port)
                      (setvbuf port 'none)
                      (set-port-encoding! port "UTF-8")
                      (set-port-conversion-strategy! port 'substitute))))
         (init! input)
         (init! output)
         (cons input output)))))

  (initialize-cli)

  (let ((config-file #f)
        (dry-run?    #f)
        (syslog-requested? #f)
	(socket-file (current-socket-file))
        (pid-file    #f)
        (secure      #t)
        (silent?     #f)
        (logfile     #f)
        (selinux? #f)
        (selinux-library-file #f)
        (selinux-init-context #f)
        (signal-port #f)
        (log-input+output #f))
    ;; Process command line arguments.
    (process-args (program-name) args
		  ""
		  (l10n "This is a service manager for Unix and GNU.")
		  not ;; Fail on unknown args.
		  (option
		    #:long-name "quiet"
		    #:takes-argument? #f
		    #:description (l10n "synonym for --silent")
		    #:action (lambda ()
                               (set! silent? #t)))
		  (option
		    #:long-name "silent" #:short-name #\S
		    #:takes-argument? #f
		    #:description (l10n "don't do output to stdout")
		    #:action (lambda ()
                               (set! silent? #t)))
		  (option
		    ;; It might actually be desirable to have an
		    ;; ``insecure'' setup in some circumstances, thus
		    ;; we provide it as an option.
		    #:long-name "insecure" #:short-name #\I
		    #:takes-argument? #f
		    #:description (l10n "don't ensure that the setup is secure")
		    #:action (lambda ()
                               (set! secure #f)))
		  (option
		    #:long-name "logfile" #:short-name #\l
		    #:takes-argument? #t #:argument-is-optional? #f
                    #:argument-name (l10n "FILE")
		    #:description (l10n  "log actions in FILE")
		    #:action (lambda (file)
			       (set! logfile file)))
		  (option
		    #:long-name "pid"
		    #:takes-argument? #t #:argument-is-optional? #t
                    #:argument-name (l10n "FILE")
		    #:description (l10n "when ready, write PID to FILE or stdout")
		    #:action (lambda (file)
			       (set! pid-file (or file #t))))
		  (option
		    #:long-name "config" #:short-name #\c
		    #:takes-argument? #t #:argument-is-optional? #f
                    #:argument-name (l10n "FILE")
		    #:description (l10n "read configuration from FILE")
		    #:action (lambda (file)
			       (set! config-file file)))
                  (option
                    #:long-name "dry-run" #:short-name #\n
                    #:takes-argument? #f
                    #:description (l10n "perform a dry run: load the \
configuration file and exit")
                    #:action (lambda ()
                               (set! dry-run? #t)))
		  (option
		    #:long-name "socket" #:short-name #\s
		    #:takes-argument? #t #:argument-is-optional? #f
                    #:argument-name (l10n "FILE")
		    #:description
		    (l10n "get commands from socket FILE")
		    #:action (lambda (file)
			       (set! socket-file file)))
                  (option
                   #:long-name "selinux"
                   #:takes-argument? #f
                   #:description
                   (l10n "initialize SELinux when running as PID 1")
                   #:action (lambda ()
                              (set! selinux? #t)))
                  (option
                   #:long-name "selinux-library"
                   #:takes-argument? #t #:argument-is-optional? #f
                   #:argument-name (l10n "FILE")
                   #:description
                   (l10n "dynamically load libselinux from FILE")
                   #:action (lambda (file)
                              (set! selinux-library-file file)))
                  (option
                   #:long-name "selinux-init-context"
                   #:takes-argument? #t #:argument-is-optional? #f
                   #:argument-name (l10n "CONTEXT")
                   #:description
                   (l10n "use SELinux CONTEXT for PID 1 after policy load")
                   #:action (lambda (context)
                              (set! selinux-init-context context)
                              (set! selinux? #t)))
                  (option
                   #:long-name "syslog"
                   #:takes-argument? #t #:argument-is-optional? #t
                   #:argument-name (l10n "FILE")
                   #:description
                   (l10n "log to the system log (syslog) at FILE or /dev/log")
                   #:action (lambda (file)
                              (when file
                                (system-log-file file))
                              (set! syslog-requested? #t))))
    (assert (string? socket-file))

    ;; Set a reasonable umask upfront.
    (umask #o022)

    ;; Make additional socket-creating services (such as the REPL) enforce
    ;; the same socket-directory policy as the main control socket.
    (current-socket-directory-secure? secure)

    ;; Select the library before '(lead selinux)' is autoloaded so its
    ;; foreign procedure bindings are resolved from the requested file.
    (when selinux-library-file
      (%selinux-library selinux-library-file))

    (when selinux?
      (catch 'system-error
        (lambda ()
          (initialize-selinux-for-pid-1 selinux-init-context))
        (lambda args
          (report-error (l10n "failed to initialize SELinux: ~a")
                        (strerror (system-error-errno args)))
          (exit 1))))

    ;; Delay file descriptors whose access may change after the SELinux domain
    ;; transition.  OPEN-SIGNAL-PORT still runs before any 'sigaction' call, so
    ;; Guile's signal delivery thread cannot have started yet.
    (set! signal-port (open-signal-port))
    (set! log-input+output (open-log-pipe))

    ;; We do this early so that we can abort early if necessary.
    (catch 'system-error
      (lambda ()
        (unless dry-run?
          (verify-dir (dirname socket-file) #:secure? secure)))
      (lambda args
        (report-error (l10n "cannot access directory of socket '~a': ~a")
                      socket-file (strerror (system-error-errno args)))
        (exit 1)))

    (define syslog?
      ;; Is lead logging to /dev/log?
      (or syslog-requested?
          (and (not logfile) (= 1 (getpid)))))

    ;; By default, enable detailed deprecation warnings.
    (unless (getenv "GUILE_WARN_DEPRECATED")
      (debug-enable 'warn-deprecated))

    (call-with-server-socket
     socket-file
     (lambda (socket)
       ;; Enable logging as first action.
       (parameterize ((log-output-port (cdr log-input+output))

                      ;; Send warnings such as deprecation warnings to the log.
                      (current-warning-port (cdr log-input+output))

                      (%current-logfile-date-format
                       (if syslog?
                           ""                     ;for the "built-in" logger
                           default-logfile-date-format))
                      (%current-service-output-port
                       ;; Send output to log and clients.
                       (make-lead-output-port
                        (if (or silent? syslog?)
                            ;; By default we'd write both to /dev/log and to
                            ;; stdout.  Redirect stdout to the bitbucket so we
                            ;; don't log twice.
                            (%make-void-port "w")
                            (current-output-port)))))

         (parameterize ((current-output-port (%current-service-output-port)))
           (set-port-encoding! (log-output-port) "UTF-8")
           (set-port-encoding! (%current-service-output-port) "UTF-8")

           ;; Log provenance info.
           (format #t "~a ~a (Guile ~a, Fibers ~a, ~a)~%"
                   package-name Version
                   (version) (fibers-version)
                   %host-type)

           (when (= 1 (getpid))
             ;; When running as PID 1, disable hard reboots upon ctrl-alt-del.
             ;; Instead, the kernel will send us SIGINT so that we can gracefully
             ;; shut down.  See ctrlaltdel(8) and kernel/reboot.c.
             (catch 'system-error
               (lambda ()
                 (disable-reboot-on-ctrl-alt-del))
               (lambda args
                 (let ((err (system-error-errno args)))
                   ;; When in a separate PID namespace, we get EINVAL (see
                   ;; 'reboot_pid_ns' in kernel/pid_namespace.c.)  We get EPERM in
                   ;; a user namespace that lacks CAP_SYS_BOOT.
                   ;; ENOSYS is returned in runc environments due to seccomp
                   ;; defaults: <https://github.com/opencontainers/runc/pull/2750>.
                   (unless (member err (list EINVAL EPERM ENOSYS))
                     (apply throw args)))))

             ;; Load the SIGSEGV/SIGABRT handler.  This is what allows PID 1 to
             ;; dump core on "/", should something go wrong.
             (false-if-exception
              (dynamic-link (string-append %pkglibdir "/crash-handler"))))

           ;; Run Fibers in such a way that it does not create any POSIX thread,
           ;; because POSIX threads and 'fork' cannot be used together.
           (run-fibers
            (lambda ()
              (with-process-monitor
                (with-service-registry

                  ;; Register and start the 'root' service.
                  (register-services (list root-service))
                  (start-service root-service)

                  (unless dry-run?
                    (if syslog?
                        (spawn-service-system-logger (car log-input+output)
                                                     #:service root-service)
                        (spawn-service-file-logger (or logfile
                                                       (if (= 1 (getpid))
                                                           (system-default-log-file)
                                                           (user-default-log-file)))
                                                   (car log-input+output)
                                                   #:service root-service)))

                  ;; Replace the default 'system*' binding with one that
                  ;; cooperates instead of blocking on 'waitpid'.  Replace
                  ;; 'primitive-load' (in C as of 3.0.9) with one that does
                  ;; not introduce a continuation barrier.  Replace 'sleep' to
                  ;; avoid blocking in user code such as 'start' methods.
                  (replace-core-bindings!
                   (newline (lambda* (#:optional (port (current-output-port)))
                              ;; As of Guile 3.0.10, 'newline' is written in C
                              ;; and thus a continuation barrier.  Replace it.
                              (put-char port #\newline)))
                   (system* (lambda command
                              (spawn-command command #:directory (getcwd))))
                   (system spawn-shell-command)
                   (primitive-load primitive-load*)
                   (call-with-input-file call-with-input-file/close-on-exec)
                   (call-with-output-file call-with-output-file/close-on-exec)
                   ((@ (guile) sleep) (@ (fibers) sleep)))

                  (if dry-run?
                      (parameterize ((currently-dry-run? dry-run?))
                        (unless ((configuration-file-loader (or config-file
                                                                (default-config-file))))
                          (primitive-exit EXIT_FAILURE)))
                      (run-daemon #:socket-file socket-file
                                  #:socket socket
                                  #:config-file (or config-file (default-config-file))
                                  #:pid-file pid-file
                                  #:signal-port signal-port
                                  #:poll-services? poll-services?)))))
            #:parallelism 1                       ;don't create POSIX threads
            #:hz 0))))  ;disable preemption, which would require POSIX threads
     #:dry-run? dry-run?)))

(define* (quit-exception-handler key #:optional value)
  "Handle the 'quit' exception, rebooting if we're running as root."
  ;; Note: The 'quit' exception does not necessarily have an associated value:
  ;; compare (exit 1) with (exit).

  ;; Most likely we're receiving 'quit' from the 'stop' method of
  ;; ROOT-SERVICE.  So, if we're running as 'root', just reboot.
  (if (and (zero? (getuid)) (= 1 (getpid)))
      (begin
        (local-output (l10n "Rebooting..."))
        (reboot))
      (begin
        (local-output (l10n "Exiting."))
        (primitive-exit 0))))              ;leave without going through Fibers

(define (call-with-command-message-port/accumulating proc)
  "Call @var{proc} passing it a procedure to retrieve the messages emitted
while evaluating it.  All the messages are accumulated until @var{proc} is
called.

This is the mechanism used in protocol version (0), now deprecated; it has the
downside that messages are withheld until the call to @var{proc}---usually the
execution of a command---has completed."
  (define message-port
    (with-fluids ((%default-port-encoding "UTF-8"))
      (open-output-string)))

  (define (get-messages)
    ;; Since the port returned by 'make-lead-output-port' is buffered,
    ;; flush before retrieve messages.
    (force-output)

    (let* ((str (get-output-string message-port))
           (lst (string-split str #\newline)))
      ;; 'string-tokenize' swallows empty lines, which is not great,
      ;; and 'string-split' doesn't distinguish between an empty line
      ;; and this empty string, which is not great either.  So we hack
      ;; our way the best we can.
      (cond ((string-null? str)
             '())
            ;; If STR ends in \n, drop the trailing empty string since
            ;; that would lead the client to print an extra newline.
            ((string-suffix? "\n" str)
             (drop-right lst 1))
            (else lst))))

  (parameterize ((%current-client-socket message-port))
    (proc get-messages)))

(define (call-with-command-message-port/streaming client proc)
  "Call @var{proc} and write to @var{client}, a port, all the messages emitted
while it is being evaluated.

This is the mechanism used in protocol (0 1); it allows messages to be
streamed to the client as soon as they are emitted."
  (define message-port
    (make-soft-port #:id "client-streaming-port"
                    #:write-string
                    (lambda (str)
                      ;; Let errors such as EPIPE through: they are handled by
                      ;; the caller.  Since the handler closes CLIENT,
                      ;; gracefully deal with that in case writes to this port
                      ;; continue.
                      (unless (port-closed? client)
                        (write-stream-data str client)))))

  (setvbuf message-port 'line 512)
  (parameterize ((%current-client-socket message-port))
    (proc (lambda ()
            (force-output)
            (force-output message-port)
            '()))))

(define (call-with-command-message-port command client proc)
  "Call @var{proc} passing it a procedure to retrieve the messages emitted
while evaluating @var{command}."
  (match (lead-command-version command)
    ((0 1 _ ...)
     ;; Newer clients support message streaming.
     (call-with-command-message-port/streaming client proc))
    ((or (0) _)
     ;; This is both the old protocol and the fallback for unknown client
     ;; versions.
     (call-with-command-message-port/accumulating proc))))

(define-syntax-rule (with-command-message-port command client get-messages
                      body ...)
  "Evaluate @var{command} and bind @var{get-messages} in the lexical extent of
@var{body} to a thunk to fetch messages emitted while evaluating
@var{command}."
  (call-with-command-message-port command client
                                  (lambda (get-messages)
                                    body ...)))

(define (process-command command port)
  "Interpret COMMAND, a command sent by the user, represented as a
<lead-command> object.  Send the reply to PORT."
  (if (lead-command? command)
      ;; We have to catch `quit' so that we can send the terminator
      ;; line to herd before we actually quit.
      (catch 'quit
        (lambda ()
          (define service-symbol
            (lead-command-service command))
          (define the-action
            (lead-command-action command))
          (define args
            (lead-command-arguments command))

          (with-command-message-port command port get-messages
            (guard (c ((or (service-error? c)
                           (formatted-message? c))
                       (write-reply (command-reply command #f
                                                   (condition->sexp c)
                                                   (get-messages))
                                    port)))

              (define service
                (or (lookup-service service-symbol)
                    (raise (condition
                            (&missing-service-error (name service-symbol))))))

              (define result
                (case the-action
                  ((start)
                   ;; Return #f or SERVICE: clients expect the service sexp.
                   (if (eq? 'running (service-status service))
                       (begin
                         (local-output (l10n "Service ~a is already running.")
		                       (service-canonical-name service))
                         service)
                       (and (apply start-service service args)
                            service)))
                  ((stop)
                   (if (service-stopped? service)
                       '()
                       (map service-canonical-name
                            (apply stop-service service args))))
                  ((follow)
                   (unless (follow-service service (%current-client-socket))
                     (if (eq? 'stopped (service-status service))
                         (raise (formatted-message
                                 (l10n "service '~a' is stopped \
and cannot be followed")
                                 (service-canonical-name service)))
                         (raise (formatted-message
                                 (l10n "service '~a' has no logger to follow")
                                 (service-canonical-name service)))))
                   '(#t))

                  ;; XXX: This used to return a list of action results, on the
                  ;; grounds that there could be several services called NAME.
                  ;; Clients like 'herd' expect a list so now we return a
                  ;; singleton.
                  (else (list (apply perform-service-action
                                     service the-action args)))))

              (write-reply (command-reply command result #f (get-messages))
                           port))))
        quit-exception-handler)
      (local-output (l10n "Invalid command."))))

(define %command-timeout
  ;; Maximum duration (seconds) after which an inactive client command port is
  ;; closed.
  5)

(define (process-connection sock)
  "Process client connection SOCK, reading and processing commands."
  (catch 'system-error
    (lambda ()
      (let loop ()
        (match (read-command sock %command-timeout)
          ((? lead-command? command)
           (process-command command sock)
           (loop))
          (#f                                ;EOF, invalid command, or timeout
           (close sock)))))
    (lambda args
      ;; Maybe we got EPIPE while writing to SOCK, or something like that.
      (false-if-exception (close sock)))))

;; Local Variables:
;; eval: (put 'with-command-message-port 'scheme-indent-function 3)
;; End:
