;; service.scm -- Representation of services.
;; Copyright (C) 2013-2026 Ludovic Courtès <ludo@gnu.org>
;; Copyright (C) 2002, 2003 Wolfgang Järling <wolfgang@pro-linux.de>
;; Copyright (C) 2014 Alex Sassmannshausen <alex.sassmannshausen@gmail.com>
;; Copyright (C) 2016 Alex Kost <alezost@gmail.com>
;; Copyright (C) 2018 Carlo Zancanaro <carlo@zancanaro.id.au>
;; Copyright (C) 2019 Ricardo Wurmus <rekado@elephly.net>
;; Copyright (C) 2020 Mathieu Othacehe <m.othacehe@gmail.com>
;; Copyright (C) 2020 Oleg Pykhalov <go.wigust@gmail.com>
;; Copyright (C) 2023 Ulf Herrman <striness@tilde.club>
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

(define-module (lead service)
  #:use-module ((fibers)
                #:hide (sleep))
  #:use-module (fibers channels)
  #:use-module (fibers operations)
  #:use-module ((fibers conditions) #:hide (condition?))
  #:use-module (fibers ivars)
  #:use-module ((fibers scheduler) #:select (yield-current-task))
  #:use-module (fibers io-wakeup)
  #:use-module (fibers timers)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-9)
  #:use-module (srfi srfi-9 gnu)
  #:use-module (srfi srfi-26)
  #:use-module (srfi srfi-34)
  #:use-module ((srfi srfi-35) #:hide (make-condition))
  #:use-module (srfi srfi-71)
  #:autoload   (ice-9 textual-ports) (get-string-all put-string)
  #:use-module (ice-9 match)
  #:use-module (ice-9 format)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 vlist)
  #:autoload   (ice-9 pretty-print) (truncated-print)
  #:use-module (lead support)
  #:use-module (lead comm)
  #:use-module (lead config)
  #:use-module (lead logger)
  #:autoload   (lead selinux) (set-selinux-exec-context)
  #:use-module (lead system)
  #:use-module (lead endpoints)
  #:use-module (lead process)
  #:use-module (lead settings)
  #:re-export (endpoint                           ;compatibility with 0.10.x
               endpoint?
               endpoint-name
               endpoint-address
               endpoint-style
               endpoint-backlog
               endpoint-socket-owner
               endpoint-socket-group
               endpoint-socket-directory-permissions
               endpoint-socket-file-permissions
               endpoint-bind-attempts
               default-bind-attempts

               process?                           ;compatibility with 1.0.x
               process-id
               process-command

               latent)                            ;convenience
  #:export (service
            service?
            service-provision
            service-requirement
            one-shot-service?
            transient-service?
            respawn-service?
            service-respawn-limit
            service-documentation

            currently-dry-run?

            service-canonical-name
            service-running-value
            service-status
            service-running?
            service-stopped?
            service-enabled?
            service-respawn-times
            service-startup-failures
            service-status-changes
            service-process-exit-statuses
            service-replacement
            service-logger
            service-recent-messages
            service-log-files
            service-action-list
            service-settings
            service-post-settings-change
            service-setting-value
            change-service-setting

            lookup-service-action
            service-defines-action?

            with-service-registry
            lookup-service
            service-name-count
            current-service

            action
            action?
            action-name
            action-procedure
            action-documentation
            actions

            change-setting-action
            get-setting-action
            setting-actions

            enable-service
            disable-service
            start-service
            start-in-the-background
            stop-service
            restart-service
            perform-service-action
            register-service-logger
            follow-service

            lookup-running
            fold-services
            service-list
            for-each-service
            respawn-service
            handle-SIGCHLD
            with-process-monitor
            start-command
            spawn-command
            spawn-shell-command
            terminate-process
            %precious-signals
            register-services
            unregister-services

            default-respawn-limit
            default-respawn-delay
            default-service-termination-handler
            default-environment-variables
            user-environment-variables
            default-service-directory
            make-process-constructor
            make-process-destructor
            make-forkexec-constructor             ;deprecated in 1.1
            make-kill-destructor                  ;deprecated in 1.1
            default-process-termination-grace-period
            exec-command
            fork+exec-command
            default-pid-file-timeout
            read-pid-file
            make-system-constructor
            make-system-destructor
            default-inetd-max-connections
            make-inetd-constructor
            make-inetd-destructor

            make-systemd-constructor
            make-systemd-destructor

            check-for-dead-services
            root-service
            %post-daemonize-hook

            &service-error
            service-error?
            &missing-service-error
            missing-service-error?
            missing-service-name

            &unknown-action-error
            unknown-action-error?
            unknown-action-name
            unknown-action-service

            &action-runtime-error
            action-runtime-error?
            action-runtime-error-service
            action-runtime-error-action
            action-runtime-error-key
            action-runtime-error-arguments

            condition->sexp

            essential-task-thunk))


(define sleep (@ (fibers) sleep))

;; Type of service actions.
(define-record-type <action>
  (make-action name proc doc)
  action?
  (name action-name)
  (proc action-procedure)
  (doc  action-documentation))

(define* (action name proc #:optional (doc "[No documentation.]"))
  "Return a new action with the given @var{name}, a symbol, that executes
@var{proc}, a one-argument procedure that is passed the service's running
value.  Use @var{doc} as the documentation of that action."
  ;; Note: In the Lead up to 0.9.x, (action SERVICE NAME), where both
  ;; SERVICE and NAME are a symbol, would invoke NAME on SERVICE.  The
  ;; assertions below should catch misuses like that.
  (check-argument-types (symbol? name)
                        (procedure? proc))

  (make-action name proc doc))

(define-record-type-serializer (action->sexp (action <action>))
  "Return an sexp representation of @var{action}."
  `(action (version 0)
           (name ,(action-name action))

           ;; This is an untranslated string.
           (documentation ,(action-documentation action))))

;; Conveniently create a list of <action> objects containing the actions for a
;; <service> object.
(define-syntax actions
  (syntax-rules ()
    ((_ (name docstring proc) rest ...)
     (cons (make-action 'name proc docstring)
           (actions rest ...)))
    ((_ (name proc) rest ...)
     (cons (make-action 'name proc "[No documentation.]")
           (actions rest ...)))
    ((_)
     '())))

(define-syntax-rule (make-actions rest ...)
  "Deprecated alias for @code{actions}."
  (begin
    (issue-deprecation-warning "The 'make-actions' macro is deprecated; \
use 'actions' instead.")
    (actions rest ...)))

(define default-respawn-delay
  ;; Delay in seconds (exact or inexact) before respawning a service.
  (make-parameter 0.1))

(define default-respawn-limit
  ;; Respawning CAR times in CDR seconds will disable the service.
  ;;
  ;; XXX: The terrible hack in (lead) using SIGALRM to work around
  ;; unreliable SIGCHLD delivery means that it might take up to 1 second for
  ;; SIGCHLD to be delivered.  Thus, arrange for the car to be lower than the
  ;; cdr.
  (make-parameter '(5 . 7)))

(define (respawn-limit-hit? respawns times seconds)
  "Return true of RESPAWNS, the list of times at which a given service was
respawned, shows that it has been respawned more than TIMES in SECONDS."
  (define now (current-time))

  ;; Note: This is O(TIMES), but TIMES is typically small.
  (let loop ((times    times)
             (respawns respawns))
    (match respawns
      (()
       #f)
      ((last-respawn rest ...)
       (or (zero? times)
           (and (> (+ last-respawn seconds) now)
                (loop (- times 1) rest)))))))

(define (default-service-termination-handler service process status)
  "Handle the termination of @var{service} by respawning it if applicable.
@var{process} is either a @code{<process>} record or a PID.  Log abnormal
termination reported by @var{status}."
  (define pid
    ;; For backward compatibility, accept receiving a PID rather than a
    ;; <process> record.
    (if (integer? process)
        process
        (process-id process)))

  (unless (zero? status)
    ;; Most likely something went wrong; log it.
    (cond ((status:exit-val status)
           =>
           (lambda (code)
             (local-output (l10n "Service ~a (PID ~a) exited with ~a.")
                           (service-canonical-name service) pid code)))
          ((status:term-sig status)
           =>
           (lambda (signal)
             (local-output (l10n "Service ~a (PID ~a) terminated with signal ~a.")
                           (service-canonical-name service) pid signal)))
          ((status:stop-sig status)
           =>
           (lambda (signal)
             (local-output (l10n "Service ~a (PID ~a) stopped with signal ~a.")
                           (service-canonical-name service)
                           pid signal)))))

  ;; Replace the service with its replacement, if it has one.
  (let ((replacement (service-replacement service)))
    (when replacement
      (register-services (list replacement))))

  (respawn-service service))

(define-record-type <service>
  (make-service provision requirement one-shot? transient?
                respawn? respawn-limit respawn-delay
                start stop actions settings post-settings-change
                termination-handler
                documentation control)
  service?
  ;; List of provided service-symbols.  The first one is also called
  ;; the `canonical name' and must be unique to this service.
  (provision     service-provision)
  ;; List of required service-symbols.
  (requirement   service-requirement)
  ;; If true, the service is a "one-shot" service: it becomes marked as
  ;; stopped as soon as its 'start' method as completed, but services that
  ;; depend on it may be started.
  (one-shot?     one-shot-service?)
  ;; If true, the service is "transient": it is unregistered as soon as it
  ;; terminates, unless it is respawned.
  (transient?    transient-service?)
  ;; If `#t', then assume the `running' slot specifies a PID and
  ;; respawn it if that process terminates.  Otherwise `#f'.
  (respawn?      respawn-service?)
  ;; Pair denoting the respawn limit of this service.
  (respawn-limit service-respawn-limit)
  ;; Delay in seconds before respawning a service.
  (respawn-delay service-respawn-delay)
  ;; The action to perform to start the service.  This must be a
  ;; procedure and may take an arbitrary amount of arguments, but it
  ;; must be possible to call it without any argument.  If the
  ;; starting attempt failed, it must return `#f'.  The return value
  ;; will be stored in the `running' slot.
  (start         service-start)
  ;; The action to perform to stop the service.  This must be a
  ;; procedure and may take an arbitrary amount of arguments, but must
  ;; be callable with exactly one argument, which will be the value of
  ;; the `running' slot.  Whatever the procedure returns will be
  ;; ignored.
  (stop          service-stop)
  ;; Additional actions that can be performed with the service.  This
  ;; currently is a list with each element (and thus each action)
  ;; being ``(name . (proc . docstring))'', but users should not rely
  ;; on this.
  (actions       service-actions)

  ;; Service settings and what to do upon change.
  (settings      service-settings)
  (post-settings-change service-post-settings-change)

  ;; Procedure called to notify that the process associated with this service
  ;; has terminated.
  (termination-handler service-termination-handler)
  ;; A description of the service.
  (documentation       service-documentation)

  ;; Control channel that encapsulates the current state of the service; send
  ;; requests such as 'start' and 'stop' on this channel.
  (control   %service-control set-service-control!))

(define (print-service service port)
  (format port "#<service ~a ~a>"
          (service-provision service)
          (number->string (object-address service) 16)))

(set-record-type-printer! <service> print-service)

(define list-of-services? (list-predicate service?))
(define list-of-actions? (list-predicate action?))

(define currently-dry-run?
  ;; Whether currently doing a dry run.
  (make-parameter #f))

(define* (service provision
                  #:key
                  (requirement '())
                  (one-shot? #f)
                  (transient? #f)
                  (respawn? #f)
                  (respawn-limit (default-respawn-limit))
                  (respawn-delay (default-respawn-delay))
                  (start *unspecified*)
                  (stop *unspecified*)
                  (settings '())
                  (post-settings-change restart-service-if-running)
                  (actions (if (pair? settings)
                               setting-actions
                               '()))
                  (termination-handler default-service-termination-handler)
                  (documentation (l10n "[No description].")))
  "Return a new service with the given @var{provision}, a list of symbols
denoting what the service provides."
  (check-argument-types (list-of-symbols? provision)
                        (list-of-symbols? requirement)
                        (procedure? start)
                        (procedure? stop)
                        (list-of-actions? actions)
                        (list-of-settings? settings)
                        (procedure? post-settings-change)
                        (boolean? respawn?))

  (make-service provision requirement one-shot? transient?
                respawn? respawn-limit respawn-delay
                start stop actions settings post-settings-change
                termination-handler
                documentation #f))

(define (service-control service)                 ;internal
  "Return the controlling channel of @var{service}."
  ;; Spawn the controlling fiber lazily, hopefully once Fibers has actually
  ;; been initialized.
  (or (%service-control service)
      (let ((control (spawn-service-controller service)))
        (set-service-control! service control)
        control)))

(define (terminate-service-controller service)
  "Ensure the controlling fiber of @var{service} is terminated (this procedure
is idempotent)."
  (when (%service-control service)
    ;; The controller sets '%service-control' to #f when it receives this
    ;; message.
    (put-message (%service-control service) 'terminate)))

(define current-service
  ;; Service currently operating.  This parameter is used to communicate the
  ;; service handle to its 'start' and 'stop' methods and to its actions.
  (make-parameter #f))

(define* (spawn-service-controller service
                                   #:key (dry-run? (currently-dry-run?)))
  "Return a channel over which @var{service} may be controlled.  When
@code{#:dry-run?} is true, perform a dry run whereby attempts to start
@var{service} have no effect, as if the service was disabled."
  ;; The service controller may eventually call 'monitor-service-process',
  ;; which expects a running process monitor.
  (assert (current-process-monitor))

  (let ((channel (make-channel)))
    (spawn-fiber
     (lambda ()
       ;; The controller writes to its current output port via 'local-output'.
       ;; Make sure that goes to the right port.  If the controller got a
       ;; wrong output port, it could crash and stop responding just because a
       ;; 'local-output' call raised an exception.
       (parameterize ((current-output-port (%current-service-output-port))
                      (current-error-port (%current-service-output-port))
                      (current-service service))
         (service-controller service channel
                             #:dry-run? dry-run?))))
    channel))

(define %max-recorded-status-changes
  ;; Maximum number of service status changes that are recorded.
  30)

(define %max-recorded-startup-failures
  ;; Maximum number of service startup failures that are recorded.
  10)

(define %max-recorded-exit-statuses
  ;; Maximum number of service process exit statuses that are recorded.
  10)

(define* (service-controller service channel #:key dry-run?)
  "Encapsulate @var{service} state and serve requests arriving on
@var{channel}.  When @code{#:dry-run?} is true, perform a dry run."
  (define *service-started* (list 'service 'started!))
  (define (started-message? obj) (eq? *service-started* obj))
  (define *service-stopped* (list 'service 'stopped!))
  (define (stopped-message? obj) (eq? *service-stopped* obj))
  (define *change-value* (list 'change 'value!))
  (define (change-value-message? obj) (eq? *change-value* obj))

  (define (pid? obj)
    ;; Return true if OBJ looks like a PID.
    (and (integer? obj) (exact? obj) (> obj 1)))

  (let-loop loop ((status 'stopped)
                  (value #f)
                  (future #f)              ;future result of ongoing operation
                  (enabled? #t)
                  (changes                     ;list of status/timestamp pairs
                   (ring-buffer %max-recorded-status-changes))
                  (failures                    ;list of timestamps
                   (ring-buffer %max-recorded-startup-failures))
                  (respawns '())               ;list of timestamps
                  (exit-statuses
                   (ring-buffer %max-recorded-exit-statuses))
                  (pending-terminations '())   ;list of PID/status pairs
                  (replacement #f)
                  (panel (panel (service-settings service)))
                  (logger #f))                 ;channel of the logger
    (define (update-status-changes status)
      ;; Add STATUS to CHANGES, the ring buffer of status changes.
      (ring-buffer-insert (cons status (current-time)) changes))

    (match (get-message channel)
      (('running reply)
       (put-message reply value)
       (loop))
      (('status reply)
       (put-message reply status)
       (loop))
      (('enabled? reply)
       (put-message reply enabled?)
       (loop))
      (('respawn-times reply)
       (put-message reply respawns)
       (loop))
      (('startup-failures reply)
       (put-message reply failures)
       (loop))
      (('status-changes reply)
       (put-message reply changes)
       (loop))
      (('exit-statuses reply)
       (put-message reply exit-statuses)
       (loop))

      ('enable                                    ;no reply
       (loop (enabled? #t)))
      ('disable                                   ;no reply
       (loop (enabled? #f)))

      (('start reply)
       (cond
        (dry-run?
         ;; Dry run, doing nothing.
         (local-output (l10n "Service ~a would have been started (dry run).")
                       (service-canonical-name service))
         (put-message reply 'disabled)
         (loop))
        (enabled?
         ;; Attempt to start SERVICE, blocking if it is already being started.
         ;; Send #f on REPLY if SERVICE was already running or being started;
         ;; otherwise send a channel on which to send SERVICE's value one it
         ;; has been started.
         (match status
           ('running
            ;; SERVICE is already running: send VALUE on REPLY.
            (put-message reply `(running ,value))
            (loop))
           ('starting
            ;; SERVICE is being started: wait until it has started and
            ;; then send VALUE on REPLY.
            (spawn-fiber
             (lambda ()
               (put-message reply `(started ,(ivar-get future)))))
            (loop))
           ('stopping
            ;; SERVICE is being stopped: wait until it is stopped, then try
            ;; starting it again.
            (spawn-fiber
             (lambda ()
               (local-output (l10n "Waiting for ~a to stop...")
                             (service-canonical-name service))
               (ivar-get future)
               (put-message channel `(start ,reply))))
            (loop))
           ('stopped
            ;; Become the one that starts SERVICE.
            (let ((notification (make-channel)))
              (spawn-fiber
               (lambda ()
                 (let ((running (get-message notification)))
                   (if running
                       (local-output (l10n "Service ~a started.")
                                     (service-canonical-name service))
                       (local-output (l10n "Service ~a failed to start.")
                                     (service-canonical-name service)))
                   (put-message channel
                                (list *service-started* running))
                   (put-message notification 'started)))) ;notify completion
              (local-output (l10n "Starting service ~a...")
                            (service-canonical-name service))
              (put-message reply notification)
              (loop (status 'starting)
                    (changes (update-status-changes 'starting))
                    (future (make-ivar)))))))
        (else
         ;; Service is disabled, doing nothing.
         (put-message reply 'disabled)
         (loop))))
      (((? started-message?) new-value)           ;no reply
       ;; When NEW-VALUE is a procedure, call it to get the actual value and
       ;; pass it a call back so it can eventually change it.
       (let ((new-value (cond ((procedure? new-value)
                               (new-value
                                (lambda (value)
                                  (put-message channel
                                               (list *change-value* value)))))
                              ((pid? new-value)   ;backward compatibility
                               (pid->process new-value))
                              (else new-value))))
         (when new-value
           (local-output (l10n "Service ~a running with value ~s.")
                         (service-canonical-name service) new-value)
           (when (and (process? new-value) logger)
             ;; Tell LOGGER which process messages come from.
             (put-message logger
                          `(set-process-id ,(process-id new-value)))))

         ;; Handle process terminations that occurred while starting.
         (for-each (match-lambda
                     ((pid . status)
                      (spawn-fiber
                       (lambda ()
                         (put-message channel
                                      `(handle-termination ,pid ,status))))))
                   pending-terminations)

         (ivar-set! future new-value)
         (let ((new-status (if (and new-value (not (one-shot-service? service)))
                               'running
                               'stopped)))
           (when (and logger (eq? 'stopped new-status))
             (put-message logger 'terminate))
           (loop (status new-status)
                 (value (and (not (one-shot-service? service)) new-value))
                 (changes (update-status-changes new-status))
                 (future #f)
                 (logger (and (not (eq? 'stopped new-status)) logger))
                 (pending-terminations '())
                 (failures (if new-value
                               failures
                               (ring-buffer-insert (current-time)
                                                   failures)))))))

      (((? change-value-message?) new-value)
       (let ((new-value (if (pid? new-value)      ;backward compatibility
                            (pid->process new-value)
                            new-value)))
         (local-output (l10n "Running value of service ~a changed to ~s.")
                       (service-canonical-name service) new-value)
         (loop (value new-value))))

      (('stop reply)
       ;; Attempt to stop SERVICE, blocking if it is already being stopped.
       ;; Send #f on REPLY if SERVICE was already running or being stopped;
       ;; otherwise send a channel on which to send a notification once it
       ;; has been stopped.
       (match status
         ('stopping
          ;; SERVICE is being stopped: wait until it is stopped and
          ;; then send #f on REPLY.
          (spawn-fiber
           (lambda ()
             (ivar-get future)
             (put-message reply #f)))
          (loop))
         ('stopped
          ;; SERVICE is stopped: send #f on REPLY.
          (put-message reply #f)
          (loop))
         ('starting
          ;; SERVICE is being started: wait until it is started, then try
          ;; stopping it again.
          (spawn-fiber
           (lambda ()
             (local-output (l10n "Waiting for ~a to start...")
                           (service-canonical-name service))
             (ivar-get future)
             (put-message channel `(stop ,reply))))
          (loop))
         ('running
          ;; Become the one that stops SERVICE.
          (let ((notification (make-channel)))
            (spawn-fiber
             (lambda ()
               (let ((stopped? (get-message notification)))
                 ;; The STOPPED? boolean is supposed to indicate success
                 ;; or failure, but sometimes 'stop' method might return a
                 ;; truth value even though the service was successfully
                 ;; stopped, hence "might have failed" below.
                 (if stopped?
                     (local-output (l10n "Service ~a stopped.")
                                   (service-canonical-name service))
                     (local-output
                      (l10n "Service ~a might have failed to stop.")
                      (service-canonical-name service)))
                 (put-message channel *service-stopped*)
                 (put-message notification 'stopped)))) ;notify completion
            (local-output (l10n "Stopping service ~a...")
                          (service-canonical-name service))
            (put-message reply notification)
            (loop (status 'stopping)
                  (changes (update-status-changes 'stopping))
                  (future (make-ivar)))))))
      ((? stopped-message?)                       ;no reply
       (local-output (l10n "Service ~a is now stopped.")
                     (service-canonical-name service))
       (ivar-set! future #f)
       (when logger
         (put-message logger 'terminate))

       (loop (status 'stopped)
             (changes (update-status-changes 'stopped))
             (value #f) (future #f) (logger #f)
             (respawns '())
             (pending-terminations '())
             (failures (ring-buffer %max-recorded-startup-failures))))

      (('handle-termination pid exit-status)      ;no reply
       ;; Handle premature termination of this service's process.
       (cond ((eq? status 'starting)
              ;; Queue the process termination to handle it when running.
              (loop (pending-terminations
                     (alist-cons pid exit-status pending-terminations))))
             ((or (memq status '(stopping stopped))
                  (and (process? value)
                       (not (= (process-id value) pid))))
              ;; Ignore termination while stopping because we are likely
              ;; terminating the process ourselves.  Ignore it while stopped
              ;; because we don't expect the process to be running then anyway.
              ;; Ignore it if our running value refers to a different process
              ;; because that means we were previously associated with this
              ;; process but are now associated with a different one.  Don't
              ;; ignore it if we aren't associated with a process because it
              ;; probably means our running value will be set by a callback
              ;; that hasn't fired yet.  We can assume this because a given
              ;; service is informed of a given process termination at most
              ;; once, and a service will only ever be notified of the
              ;; termination of an associated process.
              (loop))
             (else
              ;; Call the termination handler, which might respawn it.
              (spawn-fiber
               (lambda ()
                 (false-if-exception
                  ((service-termination-handler service)
                   service value exit-status))
                 (when logger
                   (put-message logger 'terminate))))
              (loop (status 'stopped)
                    (changes (update-status-changes 'stopped))
                    (exit-statuses
                     (ring-buffer-insert (cons exit-status (current-time))
                                         exit-statuses))
                    (value #f) (future #f) (logger #f)))))

      (('record-process-exit-status pid status)
       (loop (exit-statuses
              (ring-buffer-insert (cons status (current-time))
                                  exit-statuses))))

      ('record-respawn-time                       ;no reply
       (loop (respawns (cons (current-time) respawns))))

      (('replace-if-running new-service reply)
       (if (eq? status 'running)
           (begin
             (local-output (l10n "Recording replacement for ~a.")
                           (service-canonical-name service))
             (put-message reply #t)
             (loop (replacement new-service)))
           (begin
             (put-message reply #f)
             (loop (replacement #f)))))
      (('replacement reply)
       (put-message reply replacement)
       (loop))
      (('register-logger new-logger)              ;no reply
       (when logger
         ;; This happens when, for example, the 'start' procedure calls
         ;; 'fork+exec-command' several times: each call creates a new logger.
         (local-output
          (l10n "Registering new logger for ~a.")
          (service-canonical-name service))
         (put-message logger 'terminate))
       (loop (logger new-logger)))
      (('logger reply)
       (put-message reply logger)
       (loop))

      (('change-setting key value reply)
       (let ((result old (guard (c (#t (values c #f)))
                           (change-panel-setting panel key value))))
         (match result
           ((? condition? c)
            (put-message reply c)
            (loop))
           ((? panel? p)
            (put-message reply old)
            (loop (panel p))))))
      (('setting-panel reply)
       (put-message reply panel)
       (loop))
      (('reset-settings reply)
       (put-message reply #t)
       (loop (panel (reset-panel-settings panel))))

      ('terminate                                 ;no reply
       (if (eq? status 'stopped)
           (begin
             ;; Exit the loop, terminating this fiber.
             (set-service-control! service #f)

             ;; LOGGER should have been terminated before.
             (assert (not logger))

             #t)
           (begin
             ;; Oops, that shouldn't happen!
             (local-output
              (l10n "Attempt to terminate controller of ~a in ~a state!")
              (service-canonical-name service) status)
             (loop)))))))

;; Service errors.
(define-condition-type &service-error &error service-error?)

;; Error raised when looking up a service by name fails.
(define-condition-type &missing-service-error &service-error
  missing-service-error?
  (name missing-service-name))

(define-condition-type &unknown-action-error &service-error
  unknown-action-error?
  (service unknown-action-service)
  (action  unknown-action-name))

;; Report of an action throwing an exception in user code.
(define-condition-type &action-runtime-error &service-error
  action-runtime-error?
  (service   action-runtime-error-service)
  (action    action-runtime-error-action)
  (key       action-runtime-error-key)
  (arguments action-runtime-error-arguments))


(define (report-exception action service key args)
  "Report an exception of type KEY in user code ACTION of SERVICE."
  ;; FIXME: Would be nice to log it without sending the message to the client.
  (raise (condition (&action-runtime-error
                     (service service)
                     (action action)
                     (key key)
                     (arguments args)))))

(define (condition->sexp condition)
  "Turn the SRFI-35 error CONDITION into an sexp that can be sent over the
wire."
  (match condition
    ((? missing-service-error?)
     `(error (version 0) service-not-found
             ,(missing-service-name condition)))
    ((? unknown-action-error?)
     `(error (version 0) action-not-found
             ,(unknown-action-name condition)
             ,(service-canonical-name (unknown-action-service condition))))
    ((? action-runtime-error?)
     `(error (version 0) action-exception
             ,(action-runtime-error-action condition)
             ,(service-canonical-name (action-runtime-error-service condition))
             ,(action-runtime-error-key condition)
             ,(map result->sexp (action-runtime-error-arguments condition))))
    ((? formatted-message?)
     `(error (version 0) message
             ,(formatted-message-string condition)
             ,(formatted-message-arguments condition)))
    ((? service-error?)
     `(error (version 0) service-error))))

(define (service-canonical-name service)
  "Return the \"canonical\" name of @var{service}."
  (car (service-provision service)))

(define (service-control-message message)
  "Return a procedure to send @var{message} to the given service's control
channel and wait for its reply."
  (lambda (service)
    (let ((reply (make-channel)))
      (put-message (service-control service) (list message reply))
      (get-message reply))))

(define service-running-value
  ;; Return the "running value" of @var{service}.
  (service-control-message 'running))

(define service-status
  ;; Return the status of @var{service}, one of @code{stopped},
  ;; @code{starting}, @code{running}, or @code{stopping}.
  (service-control-message 'status))

(define service-respawn-times
  ;; Return the list of respawn times of @var{service}.
  (service-control-message 'respawn-times))

(define service-startup-failures
  ;; Return the list of recent startup failure times for @var{service}.
  (compose ring-buffer->list
           (service-control-message 'startup-failures)))

(define service-status-changes
  ;; Return the list of symbol/timestamp pairs representing recent state
  ;; changes for @var{service}.
  (compose ring-buffer->list
           (service-control-message 'status-changes)))

(define service-process-exit-statuses
  ;; Return the list of last exit statuses of @var{service}'s main process
  ;; (most recent first).
  (compose ring-buffer->list
           (service-control-message 'exit-statuses)))

(define service-enabled?
  ;; Return true if @var{service} is enabled, false otherwise.
  (service-control-message 'enabled?))

(define service-replacement
  ;; Return the replacement of @var{service}, #f if there is none.
  (service-control-message 'replacement))

(define service-logger
  ;; Return the logger of @var{service}, #f if there is none.
  (service-control-message 'logger))

(define (service-recent-messages service)
  "Return the list of recent messages logged for @var{service}."
  (or (and=> (service-logger service) logger-recent-messages)
      '()))

(define (service-log-files service)
  "Return the files where @var{service} logs messages, the empty list of there
are none."
  (or (and=> (service-logger service) logger-files)
      '()))

(define (enable-service service)
  "Enable @var{service}."
  (put-message (service-control service) 'enable))

(define (disable-service service)
  "Disable @var{service}."
  (put-message (service-control service) 'disable))

(define (register-service-logger service logger)
  "Register @var{logger}, a value as returned by
@code{spawn-service-file-logger} & co., as the logger of @var{service}."
  (put-message (service-control service)
               `(register-logger ,logger)))

(define (record-service-respawn-time service)
  "Record the current time as the last respawn time for @var{service}."
  (put-message (service-control service) 'record-respawn-time))

(define (service-running? service)
  "Return true if @var{service} is not stopped."
  (not (service-stopped? service)))

(define (service-stopped? service)
  "Return true if @var{service} is stopped."
  (eq? 'stopped (service-status service)))

(define (service-action-list service)
  "Return the list of actions implemented by @var{service} (a list of
symbols)."
  (map action-name (service-actions service)))

(define (lookup-service-action service action)
  "Return the action @var{action} of @var{service} or #f if none was found."
  (find (match-lambda
          (($ <action> name)
           (eq? name action)))
        (service-actions service)))

(define (service-defines-action? service action)
  "Return whether @var{service} implements the action @var{action}."
  (and (lookup-service-action service action) #t))

(define %one-shot-services-started
  ;; Bookkeeping of one-shot services already started.
  (make-parameter #f))                            ;#f | hash table

(define (start-in-parallel services)
  "Start @var{services} in parallel--i.e., without waiting for each one to be
started before starting the next one.  Return the subset of @var{services}
that could not be started."
  ;; Use the hash table in %ONE-SHOT-SERVICES-STARTED to keep track of
  ;; one-shot services that have been started directly or indirectly by this
  ;; call.  That way, if several services depend on the same one-shot service,
  ;; its 'start' method is invoked only once.  The hash table maps services to
  ;; ivars that eventually contain the service's running value when it was
  ;; started, #f if it failed to start.
  (parameterize ((%one-shot-services-started
                  (or (%one-shot-services-started)
                      (make-hash-table))))
    (let ((channel (make-channel)))
      (for-each (lambda (service)
                  (spawn-fiber
                   (lambda ()
                     (let ((value
                            (guard (c ((action-runtime-error? c)
                                       (local-output
                                        (l10n "Exception caught \
while starting ~a: ~s")
                                        (service-canonical-name service)
                                        (cons (action-runtime-error-key c)
                                              (action-runtime-error-arguments c)))
                                       #f))
                              (if (one-shot-service? service)
                                  (match (hashq-ref (%one-shot-services-started)
                                                    service)
                                    (#f
                                     ;; Be the first one to start SERVICE.
                                     (let ((running (make-ivar)))
                                       (hashq-set! (%one-shot-services-started)
                                                   service running)
                                       (ivar-set! running
                                                  (start-service service))
                                       (ivar-get running)))
                                    (running
                                     ;; SERVICE was already started: wait for
                                     ;; its running value and return it.
                                     (ivar-get running)))
                                  (start-service service)))))
                       (put-message channel (cons service value))))))
                services)
      (let loop ((i (length services))
                 (failures '()))
        (if (> i 0)
            (match (get-message channel)
              ((service . #f)
               (loop (- i 1) (cons service failures)))
              ((_ . _)
               (loop (- i 1) failures)))
            failures)))))

(define (lookup-service* name)
  "Like @code{lookup-service}, but raise an exception if @var{name} is not
found in the service registry."
  (match (lookup-service name)
    (#f (raise (condition (&missing-service-error (name name)))))
    (service service)))

(define (start-service service . args)
  "Start @var{service} and its dependencies, passing @var{args} to its
@code{start} method.  Return its running value, @code{#f} on failure."
  ;; It is not running; go ahead and launch it.
  (let ((problems
	 ;; Resolve all dependencies.
	 (start-in-parallel (map lookup-service*
                                 (service-requirement service)))))
    (if (pair? problems)
        (begin
          (for-each (lambda (problem)
	              (local-output (l10n "Service ~a depends on ~a.")
			            (service-canonical-name service)
			            (service-canonical-name problem)))
                    problems)
          #f)
        ;; Start the service itself.
        (let ((reply (make-channel)))
          (put-message (service-control service) `(start ,reply))
          (match (get-message reply)
            (('running value)
             ;; SERVICE was already running.
             value)
            (('started value)
             ;; We lost the race: service was started concurrently, leading to
             ;; VALUE (#f means failure to start).
             value)
            ('disabled
             (local-output (l10n "Service ~a is currently disabled.")
                           (service-canonical-name service))
             (service-running-value service))
            ((? channel? notification)
             ;; We won the race: we're responsible for starting SERVICE
             ;; and sending its running value on NOTIFICATION.
             (let ((running
                    (catch #t
                      (lambda ()
                        ;; Make sure the 'start' method writes
                        ;; messages to the right port.
                        (parameterize ((current-output-port
                                        (%current-service-output-port))
                                       (current-error-port
                                        (%current-service-output-port))
                                       (current-service service))
                          (apply (service-start service) args)))
                      (lambda (key . args)
                        (put-message notification #f)
                        (report-exception 'start service key args)))))
               (put-message notification running)

               ;; Wait until the state of SERVICE has been updated.
               (get-message notification)

               (local-output (if running
			         (l10n "Service ~a has been started.")
                                 (l10n "Service ~a could not be started."))
			     (service-canonical-name service))
               running)))))))

(define (required-by? service dependent)
  "Returns #t if DEPENDENT directly requires SERVICE in order to run.  Returns
#f otherwise."
  (and (find (lambda (dependency)
               (memq dependency (service-provision service)))
             (service-requirement dependent))
       #t))

;; Stop the service, including services that depend on it.  If the
;; latter fails, continue anyway.  Return `#f' if it could be stopped.
(define (stop-service service . args)
  "Stop @var{service} and any service that depends on it.  Return the list of
services that have been stopped (including transitive dependent services).

If @var{service} is not running, print a warning and return its canonical name
in a list."
  (if (service-stopped? service)
      (begin
        (local-output (l10n "Service ~a is not running.")
                      (service-canonical-name service))
        (list service))
      (let ((stopped-dependents
             (fold-services (lambda (other acc)
                              (if (and (service-running? other)
                                       (required-by? service other))
                                  (let ((stopped-services (stop-service/guarded other)))
                                    (if stopped-services
                                        (append stopped-services acc)
                                        acc))
                                  acc))
                            '())))
        ;; Stop the service itself.
        (let ((reply (make-channel)))
          (put-message (service-control service) `(stop ,reply))
          (match (get-message reply)
            (#f
             #f)
            ((? channel? notification)
             (catch #t
               (lambda ()
                 (define stopped?
                   (parameterize ((current-service service))
                     (not (apply (service-stop service)
                                 (service-running-value service)
                                 args))))
                 (put-message notification stopped?))
               (lambda (key . args)
                 ;; Special case: 'root' may quit.
                 (and (eq? root-service service)
                      (eq? key 'quit)
                      (apply quit args))
                 (put-message notification #f)
                 (report-exception 'stop service key args)))

             ;; Wait until the state of SERVICE is 'stopped.
             (get-message notification))))

        (when (transient-service? service)
          (put-message (current-registry-channel)
                       `(unregister ,(list service)))
          (local-output (l10n "Transient service ~a unregistered.")
                        (service-canonical-name service)))

        ;; Replace the service with its replacement, if it has one.
        (let ((replacement (service-replacement service)))
          (when replacement
            (register-services (list replacement)))

          (cons (or replacement service) stopped-dependents)))))

(define (restart-service service . args)
  "Restart @var{service} and all its dependents, first calling
@code{stop-service} on @var{service}, then calling @code{start-service} with
@var{args} for @var{service} and zero extra arguments for its dependents."
  (let ((stopped-services (stop-service service)))
    (for-each (lambda (restarting)
                (if (eq? restarting service)
                    (apply start-service restarting args)
                    (start-service restarting)))
              (remove transient-service? stopped-services))))

(define (restart-service-if-running service)
  "Restart @var{service}, but only if it is currently running."
  ;; This is not atomic but it's good enough.
  (when (eq? 'running (service-status service))
    (restart-service service)))

(define (perform-service-action service the-action . args)
  "Perform @var{the-action} (a symbol such as @code{'restart} or @code{'status})
on @var{service}, passing it @var{args}.  The meaning of @var{args} depends on
the action."
  (define default-action
    ;; All actions which are handled here might be called even if the
    ;; service is not running, so they have to take this into account.
    (case the-action
      ;; Restarting is done in the obvious way.  ARGS is passed to SERVICE
      ;; only.
      ((restart)
       (lambda (running . args)
         (apply restart-service service args)))
      ((status)
       ;; Return the service itself.  It is automatically converted to an sexp
       ;; via 'result->sexp' and sent to the client.
       (lambda (_) service))
      ((enable)
       (lambda (_)
         (enable-service service)
         (local-output (l10n "Enabled service ~a.")
                       (service-canonical-name service))))
      ((disable)
       (lambda (_)
         (disable-service service)
         (local-output (l10n "Disabled service ~a.")
                       (service-canonical-name service))))
      ((doc)
       (lambda (_ . args)
         (assert (%current-client-socket))

         ;; The call to 'display-service-documentation' exists for
         ;; compatibility with clients written for 1.0 and earlier: it renders
         ;; documentation on the server-side and streams it to the client.
         ;; This is inflexible and prevents translation in the client's
         ;; locale, so...
         (display-service-documentation service args
                                        (%current-client-socket))

         ;; ... starting from 1.1, we instead return raw data, including
         ;; untranslated strings, so the client can present it as it wants.
         `(service-documentation
           (version 0)
           (provision ,(service-provision service))
           (documentation ,(service-documentation service))
           (actions ,(service-actions service))
           (settings ,(panel->sexp (service-panel service))))))
      (else
       (lambda _
         ;; FIXME: Unknown service.
         (raise (condition (&unknown-action-error
                            (service service)
                            (action the-action))))))))

  (let ((proc (or (and=> (lookup-service-action service the-action)
                         action-procedure)
		  default-action)))
    ;; Invoking THE-ACTION is allowed even when the service is not running, as
    ;; it provides generally useful functionality and information.
    (catch #t
      (lambda ()
        ;; PROC may return any number of values (e.g., if PROC is
        ;; 'eval-in-user-module'), including zero values, but callers expect a
        ;; single value.  Deal with it gracefully.
        (call-with-values
            (lambda ()
              (parameterize ((current-service service))
                (apply proc (service-running-value service) args)))
          (case-lambda
            (() *unspecified*)
            ((first . rest) first))))
      (lambda (key . args)
        ;; Special case: 'root' may quit.
        (and (eq? root-service service)
             (eq? key 'quit)
             (apply quit args))

        ;; Re-throw service errors that the caller will handle.
        (cond ((and (eq? key '%exception)         ;Guile 3.x
                    (or (service-error? (car args))
                        (formatted-message? (car args))))
               (raise-exception (car args)))
              (else
               (report-exception the-action service key args)))))))

(define (display-action-documentation action port)
  "Display documentation about @var{action} on @var{port}."
  (format port "~a:~%  ~a~%"
          (action-name action)
          (action-documentation action)))

(define (follow-service service port)
  "Follow @var{service}, writing its logger's output to @var{port} until
either @var{service} is stopped or writing to @var{port} returns an error such
as EPIPE.  Return false when @var{service} lacks a logger, true otherwise."
  (match (service-logger service)
    (#f
     #f)
    (logger
     (let ((channel (make-channel))
           (done (list 'done)))
       (define (done? x)
         (eq? x done))

       (put-message logger `(subscribe ,channel))
       (local-output (l10n "Following service ~a...")
                     (service-canonical-name service))
       (let loop ((unsubscribing? #f))
         (match (get-message channel)
           ((? eof-object?)
            (local-output (l10n "End of file while following ~a.")
                          (service-canonical-name service))
            #t)
           ((? done?)
            ;; The request to unsubscribe has been processed and no more
            ;; messages will be received from LOGGER.
            (local-output (l10n "Follower of ~a unsubscribed.")
                          (service-canonical-name service))
            #t)
           (line
            (if unsubscribing?
                (loop #t)
                (match (catch 'system-error
                         (lambda ()
                           ;; This might throw to EPIPE or similar.
                           ;; XXX: We don't get EPIPE until there's something to
                           ;; write to PORT.  It would be ideal to stop as soon as
                           ;; the other end has disconnected.
                           (put-string port line)
                           (newline port)
                           'continue)
                         (lambda args
                           (local-output
                            (l10n "While following ~a: ~a; unsubscribing.")
                            (service-canonical-name service)
                            (strerror (system-error-errno args)))

                           ;; While the 'unsubscribe' message is being sent,
                           ;; LOGGER may still be sending us data.  Thus, send
                           ;; it asynchronously and wait until DONE has been
                           ;; received.
                           (spawn-fiber
                            (lambda ()
                              (put-message logger
                                           `(unsubscribe ,channel ,done))))
                           'unsubscribing))
                  ('continue
                   (loop unsubscribing?))
                  ('unsubscribing
                   (loop #t)))))))))))

(define service-panel
  ;; Return the setting panel of the given service.
  (service-control-message 'setting-panel))

(define service-setting-value
  (case-lambda
    ((service name)
     "Return the current value of setting @var{name} of @var{service}.  Raise an
exception if @var{name} does not name a setting of @var{service}."
     (panel-setting-value (service-panel service) name))
    ((name)
     "Return the value of setting @var{name} for the current service."
     (assert (current-service))
     (service-setting-value (current-service) name))))

(define (change-service-setting service name value)
  "Change the value of setting @var{name} of @var{service} to @var{value}.
Raise an exception if @var{name} is not a known setting of @var{service} or if
the type of @var{value} does not match the type of that setting."
  (let ((reply (make-channel)))
    (put-message (service-control service)
                 `(change-setting ,name ,value ,reply))
    (match (get-message reply)
      ((? condition? c)
       (raise c))
      (old-value
       ;; TRANSLATORS: "Setting" is used as a noun here; the placeholder right
       ;; before the word "setting" is the name of that setting.
       (local-output (l10n "Changed '~a' setting of '~a' from ~s to ~s")
                     name (service-canonical-name service)
                     old-value value)
       ((service-post-settings-change service) service)
       #t))))

(define (reset-service-settings service)
  "Reset the settings of @var{service} to their default value."
  (let ((reply (make-channel)))
    (put-message (service-control service) `(reset-settings ,reply))
    (get-message reply)
    ((service-post-settings-change service) service)
    #t))

(define (parse-setting service name arguments)
  "Parse @var{arguments} as a value for setting @var{name} of @var{service}."
  (let* ((panel (service-panel service))
         (setting (panel-setting panel name)))
    (arguments->typed-value (setting-type setting) arguments)))

(define change-setting-action
  (with-delayed-translation
    (action 'set
            (lambda (_ name . arguments)
              ;; Change setting NAME to VALUE.
              (let ((name (string->symbol name)))
                (change-service-setting (current-service) name
                                        (parse-setting (current-service)
                                                       name arguments))))
            (l10n "Change the value of a setting."))))

(define get-setting-action
  (with-delayed-translation
    (action 'get
            (lambda (_ name)
              ;; Display the value of setting NAME as Scheme.
              (format #t "~s~%"
                      (panel-setting-value
                       (service-panel (current-service))
                       (string->symbol name))))
            (l10n "Get the value of a setting."))))

(define reset-settings-action
  (with-delayed-translation
    (action 'reset
            (lambda (_)
              ;; Reset all the settings to their default value.
              (let ((service (current-service)))
                (reset-service-settings service)
                ((service-post-settings-change service) service)
                (local-output
                 (l10n "Settings of '~a' reset to their default value.")
                 (service-canonical-name (current-service)))))
            (l10n "Reset this service settings to their default value."))))

(define setting-actions
  ;; List of actions related to service settings.
  (list change-setting-action get-setting-action reset-settings-action))

(define (display-service-documentation service args port) ;deprecated in 1.1
  "Write to @var{port} documentation about @var{service}.  @var{args} is a
list of arguments specifying additional options."
  (match args
    (()
     ;; No further argument given -> Normal level of detail.
     (display (service-documentation service) port))
    (((or "full" "short"))
     ;; XXX: This was supposed to provide different levels of detail.
     (display (service-documentation service) port))
    (("action" . actions)
     ;; Display documentation of given actions.
     (for-each
      (lambda (the-action)
        (let ((action-object
               (lookup-service-action service (string->symbol the-action))))
          (unless action-object
            (raise (condition (&unknown-action-error
                               (action the-action)
                               (service service)))))
          (format port "~a: ~a" the-action
                  (action-documentation action-object))))
      actions))
    (("list-actions")
     (for-each (lambda (name)
                 (let ((action (lookup-service-action service name)))
                   (display-action-documentation action port)))
               (service-action-list service)))
    ((keyword . _)
     (raise (formatted-message (l10n "unknown keyword '~a' of 'doc' action")
                               keyword)))))

(define (panel->sexp panel)
  "Return an sexp representing the settings of @var{panel} and their current
value."
  (map (lambda (setting)
         `(setting (name ,(setting-name setting))
                   (type ,(type-name (setting-type setting)))
                   (default ,(setting-default-value setting))
                   (value ,(panel-setting-value panel
                                                (setting-name setting)))
                   ;; Untranslated documentation.
                   (documentation ,(setting-documentation setting))))
       (panel-settings panel)))

(define-record-type-serializer (service->sexp (service <service>))
  "Return a representation of SERVICE as an sexp meant to be consumed by
clients."
  ;; Parameterize 'current-service' since this might be necessary when
  ;; serializing SERVICE's running value--e.g., if its command is a latent
  ;; value that calls 'service-setting-value'.
  (parameterize ((current-service service))
    `(service (version 0)                         ;protocol version
              (provides ,(service-provision service))
              (requires ,(service-requirement service))
              (respawn? ,(respawn-service? service))
              (docstring ,(service-documentation service))

              ;; Status.  Use 'result->sexp' for the running value to make sure
              ;; that whole thing is valid read syntax; we do not want things
              ;; like #<undefined> to be sent to the client.
              (enabled? ,(service-enabled? service))
              (running ,(result->sexp (service-running-value service)))
              (conflicts ())                      ;deprecated
              (last-respawns ,(service-respawn-times service))
              (status-changes ,(service-status-changes service))
              (startup-failures ,(service-startup-failures service))
              (status ,(service-status service))
              (one-shot? ,(one-shot-service? service))
              (transient? ,(transient-service? service))
              (respawn-limit ,(service-respawn-limit service))
              (respawn-delay ,(service-respawn-delay service))
              (actions ,(map action-name (service-actions service)))
              (exit-statuses ,(service-process-exit-statuses service))
              (recent-messages ,(service-recent-messages service))
              (log-files ,(service-log-files service))
              (pending-replacement? ,(->bool (service-replacement service)))
              (settings ,(panel->sexp (service-panel service))))))


;;;
;;; Service registry.
;;;

(define (service-registry channel)
  "Encapsulate lead state (registered and running services) and serve
requests arriving on @var{channel}."
  (let loop ((registered vlist-null))
    (define (unregister services)
      ;; Terminate the controller of each of SERVICES and return REGISTERED
      ;; minus SERVICES.
      (for-each terminate-service-controller services)
      (vhash-fold (lambda (name service result)
                    (if (memq service services)
                        result
                        (vhash-consq name service result)))
                  vlist-null
                  registered))

    (define* (register service #:optional (registered registered))
      ;; Add SERVICE to REGISTER and return it.
      (fold (cut vhash-consq <> service <>)
            registered
            (service-provision service)))

    (match (get-message channel)
      (('register service)                        ;no reply
       ;; Register SERVICE or, if its name is provided by an
       ;; already-registered service, make it a replacement for that service.
       ;; There cannot be two services providing the same name.
       (match (any (lambda (name)
                     (vhash-assq name registered))
                   (service-provision service))
         (#f
          (loop (register service)))
         ((_ . old)
          (let ((reply (make-channel)))
            (put-message (service-control old)
                         `(replace-if-running ,service ,reply))
            (match (get-message reply)
              (#t (loop registered))
              (#f
               (unless (service-enabled? old)
                 ;; Inherit the disabled flag.
                 (disable-service service))
               (loop (register service
                               (unregister (list old))))))))))
      (('unregister services)                     ;no reply
       (match (remove service-stopped? services)
         (()
          (loop (unregister services)))
         (lst                                     ;
          (local-output
           (l10n "Cannot unregister service~{ ~a,~} which is still running"
                 "Cannot unregister services~{ ~a,~} which are still running"
                 (length lst))
           (map service-canonical-name lst))
          (loop registered))))
      (('lookup name reply)
       ;; Look up NAME and return it, or #f, to REPLY.
       (put-message reply
                    (match (vhash-assq name registered)
                      (#f #f)
                      ((_ . service) service)))
       (loop registered))
      (('service-list reply)
       (put-message reply (vlist->list registered))
       (loop registered))
      (('service-name-count reply)
       (put-message reply (vlist-length registered))
       (loop registered)))))

(define (essential-task-thunk name proc . args)
  "Return a thunk that calls PROC with ARGS and keeps calling it if it returns
or throws."
  (lambda ()
    ;; PROC should never return.  If it does, log the problem and
    ;; desperately attempt to restart it.
    (let loop ()
      (catch #t
        (lambda ()
          (apply proc args)
          (local-output (l10n "Essential task ~a exited unexpectedly.")
                        name))
        (lambda args
          (local-output
           (l10n "Uncaught exception in essential task ~a: ~s")
           name args)))

      ;; Restarting is not enough to recover because all state has been
      ;; lost, but it might be enough to halt the system.
      (loop))))

(define (essential-task-launcher name proc)
  "Return a thunk that runs @var{proc} in a fiber, endlessly (an essential
task is one that should never fail)."
  (lambda ()
    (define channel
      (make-channel))

    (spawn-fiber (essential-task-thunk name proc channel))

    channel))

(define spawn-service-registry
  (essential-task-launcher 'service-registry service-registry))

(define current-registry-channel
  ;; The channel to communicate with the current service monitor.
  (make-parameter #f))

(define (call-with-service-registry thunk)
  (parameterize ((current-registry-channel (spawn-service-registry)))
    (thunk)))

(define-syntax-rule (with-service-registry exp ...)
  "Spawn a new service monitor and evaluate @var{exp}... within that dynamic extent.
This allows @var{exp}... and their callees to send requests to delegate
service state and to send requests to the service monitor."
  (call-with-service-registry (lambda () exp ...)))



(define (start-in-the-background services)
  "Start the services named by @var{services}, a list of symbols, in the
background.  In other words, this procedure returns immediately without
waiting until all of @var{services} have been started.

This procedure can be useful in a configuration file because it lets you
interact right away with lead using the @command{herd} command."
  (define (lookup name)
    (match (lookup-service name)
      (#f
       (local-output (l10n "Service '~a' is unknown and cannot be started.")
                     name)
       #f)
      (service
       service)))

  (spawn-fiber
   (lambda ()
     (let ((services (filter-map lookup services)))
       (match (start-in-parallel services)
         (()
          (local-output
           (l10n "Successfully started ~a service in the background."
                 "Successfully started ~a services in the background."
                 (length services))
           (length services)))
         (failures
          (local-output
           (l10n "The following service could not be started in the \
background:~{ ~a~}."
                 "The following services could not be started in the \
background:~{ ~a~}."
                 (length failures))
           (delete-duplicates
            (map service-canonical-name failures))))))))

  ;; 'spawn-fiber' returns zero values, which can confuse callees; return one.
  *unspecified*)

(define (lookup-running name)
  "Return the running service that provides @var{name}, or false if none."
  (match (lookup-service name)
    (#f #f)
    (service
     (and (eq? 'running (service-status service))
          service))))


;;;
;;; Starting/stopping services.
;;;

(define (default-service-directory)
  "Return the default current directory from which a service is started."
  (define (ensure-valid directory)
    (if (and (file-exists? directory)
             (file-is-directory? directory))
        directory
        "/"))

  (if (zero? (getuid))
      "/"
      (ensure-valid (or (getenv "HOME")
                        (and=> (catch-system-error (getpw (getuid)))
                               passwd:dir)
                        (getcwd)))))

(define (service-setting->procedure service name)
  "Return a procedure that, when called with zero arguments, returns the value
of setting @var{name} of @var{service} and, when called with one argument,
changes that setting to the given value.

This is meant to provide an interface similar to that of SRFI-39 parameters."
  (case-lambda
    (()
     (service-setting-value service name))
    ((value)
     (change-service-setting service name value))))

(define* (user-environment-variables #:optional
                                     (name-or-id (getuid))
                                     (environment-variables
                                      (default-environment-variables)))
  "Return the value of @var{environment-variables} with @env{HOME} and
@env{USER} replaced by correct values for user @var{name-or-id}."
  (let ((pw (getpw name-or-id)))
    (cons* (string-append "HOME=" (passwd:dir pw))
           (string-append "USER=" (passwd:name pw))
           (remove (lambda (x)
                     (or (string-prefix? "HOME=" x)
                         (string-prefix? "USER=" x)))
                   environment-variables))))

(define* (read-pid-file file #:key (max-delay (default-pid-file-timeout))
                        (validate-pid? #f))
  "Wait for MAX-DELAY seconds for FILE to show up, and read its content as a
number.  Return #f if FILE was not created or does not contain a number;
otherwise return the number that was read (a PID).

When VALIDATE-PID? is true, succeed if and only if the number that was read is
the PID of an existing process in the current PID namespace.  This test cannot
be used if FILE might contain a PID from another PID namespace--i.e., the
daemon writing FILE is running in a separate PID namespace."
  (define start (current-time))

  (define (sleep* n)
    ;; In general we want to use (@ (fibers) sleep) to yield to the scheduler.
    ;; However, this code might be non-suspendable--e.g., if the user calls
    ;; the 'start' method right from their config file, which is loaded with
    ;; 'primitive-load', which is a continuation barrier.  Thus, this variant
    ;; checks whether it can suspend and picks the right 'sleep'.
    (if (yield-current-task)
        (begin
          (set! sleep* (@ (fibers) sleep))
          (sleep n))
        (begin
          (set! sleep* (@ (guile) sleep))
          ((@ (guile) sleep) n))))

  (let loop ()
    (define (try-again)
      (and (< (current-time) (+ start max-delay))
           (begin
             ;; FILE does not exist yet, so wait and try again.
             (sleep* 1)                         ;yield to the Fibers scheduler
             (loop))))

    (catch 'system-error
      (lambda ()
        (match (string->number
                (string-trim-both
                 (call-with-input-file file get-string-all)))
          (#f
           ;; If we didn't get an integer, it may be because the daemon didn't
           ;; create FILE atomically and isn't done writing to it.  Try again.
           (try-again))
          ((? integer? pid)
           ;; It's possible, though unlikely, that PID is not a valid PID, for
           ;; instance because writes to FILE did not complete.  When
           ;; VALIDATE-PID? is true, check that PID is valid in the current
           ;; PID namespace.
           (if (or (not validate-pid?)
                   (catch-system-error (kill pid 0) #t))
               pid
               (try-again)))))
      (lambda args
        (let ((errno (system-error-errno args)))
          (if (= ENOENT errno)
              (try-again)
              (apply throw args)))))))

(define (format-supplementary-groups supplementary-groups)
  (list->vector (map (lambda (group) (group:gid (getgr group)))
                     supplementary-groups)))

(define* (exec-command command
                       #:key
                       (user #f)
                       (group #f)
                       (supplementary-groups '())
                       (log-file #f)
                       (log-port #f)
                       (input-port #f)
                       (extra-ports '())
                       (directory (default-service-directory))
                       (file-creation-mask #f)
                       (create-session? #t)
                       (environment-variables (default-environment-variables))
                       (resource-limits '())
                       (nice #f)
                       (selinux-context #f))
  "Run COMMAND as the current process from DIRECTORY, with FILE-CREATION-MASK
if it's true, and with ENVIRONMENT-VARIABLES (a list of strings like
\"PATH=/bin\").  File descriptors 1 and 2 are kept as is or redirected to
either LOG-PORT or LOG-FILE if it's true, whereas file descriptor 0 (standard
input) points to INPUT-PORT or /dev/null.

EXTRA-PORTS are made available starting from file descriptor 3 onwards; all
other file descriptors are assumed to be marked as O_CLOEXEC.  When
CREATE-SESSION? is true, call 'setsid' first.

Guile's SETRLIMIT procedure is applied on the entries in RESOURCE-LIMITS.  For
example, a valid value would be '((nproc 10 100) (nofile 4096 4096)).

When true, NICE must be an integer between -20 and 20 specifying the \"nice
value\" of this process and its children (a higher nice value means the
process is scheduled less frequently).

By default, COMMAND is run as the current user.  If the USER keyword
argument is present and not false, change to USER immediately before
invoking COMMAND.  USER may be a string, indicating a user name, or a
number, indicating a user ID.  Likewise, COMMAND will be run under the
current group, unless the GROUP keyword argument is present and not
false, or the USER argument is present and not false (in which case the group
of USER is taken).  When SELINUX-CONTEXT is true, it must be a raw SELinux
security context to install for the next exec.  It has no effect when SELinux
is disabled."
  (define actual-group
    (or group
        (and=> user
               (compose group:name getgrgid passwd:gid getpw))))

  (match command
    ((program args ...)
     (when create-session?
       ;; Become the leader of a new session and session group.
       ;; Programs such as 'mingetty' expect this.
       (setsid))

     (for-each (cut apply setrlimit <>) resource-limits)

     (chdir directory)
     (environ environment-variables)

     ;; Redirect stdin.
     ;; Make sure file descriptor zero is used, so we don't end up reusing
     ;; it for something unrelated, which can confuse some packages.
     (let ((stdin (if input-port
                      (fileno input-port)
                      (open-fdes "/dev/null" O_RDONLY))))
       (dup2 stdin 0)
       (unless (or input-port (= 0 stdin))
         (close-fdes stdin)))

     (when (or log-port log-file)
       (catch #t
         (lambda ()
           ;; Redirect stout and stderr to use LOG-FILE.
           (dup2 (if log-file
                     (open-fdes log-file (logior O_CREAT O_WRONLY O_APPEND)
                                #o600)
                     (fileno log-port))
                 1)
           (dup2 1 2)

           ;; Make EXTRA-PORTS available starting from file descriptor 3.
           ;; This clears their FD_CLOEXEC flag.
           (let loop ((fd    3)
                      (ports extra-ports))
             (match ports
               (() #t)
               ((port rest ...)
                (dup2 (fileno port) fd)
                (loop (+ 1 fd) rest)))))

         (lambda (key . args)
           (when log-file
             (format (current-error-port)
                     "failed to open log-file ~s:~%" log-file))
           (print-exception (current-error-port) #f key args)
           (primitive-exit 1))))

     ;; setgid must be done *before* setuid, otherwise the user will
     ;; likely no longer have permissions to setgid.
     (when actual-group
       (catch #t
         (lambda ()
           ;; Clear supplementary groups.
           (setgroups (format-supplementary-groups supplementary-groups))
           (setgid (group:gid (getgr actual-group))))
         (lambda (key . args)
           (format (current-error-port)
                   "failed to change to group ~s:~%" actual-group)
           (print-exception (current-error-port) #f key args)
           (primitive-exit 1))))

     (when user
       (catch #t
         (lambda ()
           (setuid (passwd:uid (getpw user))))
         (lambda (key . args)
           (format (current-error-port)
                   "failed to change to user ~s:~%" user)
           (print-exception (current-error-port) #f key args)
           (primitive-exit 1))))

     (when file-creation-mask
       (umask file-creation-mask))

     (when nice
       (catch 'system-error
         (lambda ()
           (setpriority PRIO_PGRP 0 nice))
         (lambda args
           (format (current-error-port)
                   "failed to change nice value of ~a to ~a: ~a~%"
                   (getpid) nice
                   (strerror (system-error-errno args))))))

     (when selinux-context
       (set-selinux-exec-context selinux-context))

     (catch 'system-error
       (lambda ()
         ;; File descriptors used internally are all marked as close-on-exec,
         ;; so we can fearlessly go ahead.
         (apply execlp program program args))
       (lambda args
         (format (current-error-port)
                 "exec of ~s failed: ~a~%"
                 program (strerror (system-error-errno args)))
         (primitive-exit 1))))))

(define %precious-signals
  ;; Signals that the lead process handles.
  (list SIGCHLD SIGINT SIGHUP SIGTERM))

(define (handle-unrecoverable-exception command exception)
  "Handle @var{exception}, raised while attempting to execute @var{command}, by
attempting to report it and exiting with a non-zero code."
  (false-if-exception
   (local-output (l10n "Failed to run~{ ~s~}: ~a")
                 command
                 (if (exception-with-kind-and-args? exception)
                     (string-trim-right
                      (call-with-output-string
                        (lambda (port)
                          (print-exception port #f (exception-kind exception)
                                           (exception-args exception)))))
                     (object->string exception))))
  (primitive-exit 127))

(define-syntax-rule (with-exit-on-failure command exp ...)
  "Evaluate @var{exp}.  Exit with a non-zero code if an exception is raised."
  (guard (c (#t (handle-unrecoverable-exception command c)))
    exp ...))

(define* (fork+exec-command command
                            #:key
                            (user #f)
                            (group #f)
                            (supplementary-groups '())
                            (log-file #f)
                            (input-port #f)
                            (log-encoding "UTF-8")
                            (extra-ports '())
                            (directory (default-service-directory))
                            (file-creation-mask #f)
                            (create-session? #t)
                            (environment-variables
                             (default-environment-variables))
                            (listen-pid-variable? #f)
                            (resource-limits '())
                            (nice #f)
                            (selinux-context #f))
  "Spawn a process that executes @var{command} as per @code{exec-command}, and
return its PID.  When @var{listen-pid-variable?} is true, augment
@var{environment-variables} with a definition of the @env{LISTEN_PID}
environment variable used for systemd-style \"socket activation\"."
  (define (child-thunk log-input log-output)
    (lambda ()
      ;; Exit the child process with non-zero when something throws, such as the
      ;; 'chdir' or 'execl' calls made by 'exec-command'.
      (with-exit-on-failure command
        ;; First restore the default handlers.
        (for-each (cut sigaction <> SIG_DFL) %precious-signals)

        ;; Unblock any signals that have been blocked by the parent process.
        (unblock-signals %precious-signals)

        (close-port log-input)
        (exec-command command
                      #:user user
                      #:group group
                      #:supplementary-groups supplementary-groups
                      #:log-port log-output
                      #:input-port input-port
                      #:extra-ports extra-ports
                      #:directory directory
                      #:file-creation-mask file-creation-mask
                      #:create-session? create-session?
                      #:environment-variables
                      (if listen-pid-variable?
                          (cons (string-append "LISTEN_PID="
                                               (number->string (getpid)))
                                environment-variables)
                          environment-variables)
                      #:resource-limits resource-limits
                      #:nice nice
                      #:selinux-context selinux-context))))

  (check-argument-types (list-of-strings? command)
                        (list-of-strings? environment-variables)
                        (optional-integer? nice)
                        (optional-string? selinux-context))

  (match (pipe O_CLOEXEC)
    ((log-input . log-output)
     (let* ((pid (fork/monitor (child-thunk log-input log-output)))
            (log-input (non-blocking-port log-input)))
       (close-port log-output)

       (when log-encoding
         (set-port-encoding! log-input log-encoding))

       ;; Do not crash when LOG-INPUT contains data that does not
       ;; conform LOG-ENCODING.  XXX: The 'escape strategy would be
       ;; nicer but it's not implemented in (ice-9 suspendable-ports):
       ;; <https://issues.guix.gnu.org/54538>.
       (set-port-conversion-strategy! log-input 'substitute)

       (if log-file
           (catch 'system-error
             (lambda ()
               (spawn-service-file-logger log-file log-input))
             (lambda args
               ;; LOG-FILE could not be created so terminate PID.
               (terminate-process pid SIGTERM)
               (apply throw args)))
           (spawn-service-builtin-logger (match command
                                           ((command . _)
                                            (basename command)))
                                         log-input))
       pid))))

(define (record-process-exit-status pid status)
  "Record in the current service, if any, the exit STATUS of process PID."
  (when (current-service)
    (put-message (service-control (current-service))
                 `(record-process-exit-status ,pid ,status))
    #t))

(define* (make-process-constructor command
                                   #:key
                                   (user #f)
                                   (group #f)
                                   (supplementary-groups '())
                                   (log-file #f)
                                   (input-port #f)
                                   (directory (default-service-directory))
                                   (file-creation-mask #f)
                                   (create-session? #t)
                                   (environment-variables
                                    (latent (default-environment-variables)))
                                   (resource-limits '())
                                   (nice #f)
                                   (selinux-context #f)
                                   (pid-file #f)
                                   (pid-file-timeout #f))
  "Return a procedure that creates a child process, closes all file
descriptors except the standard output and standard error descriptors, sets
the current directory to @var{directory}, sets the umask to
@var{file-creation-mask} unless it is @code{#f}, changes the environment to
@var{environment-variables} (using the @code{environ} procedure), sets the
current user to @var{user} (unless it is @code{#f}) and the current group to
@var{group} or to the group of @var{user} if it is @code{#f}, and executes
@var{command} (a list of strings.)

Note that @var{environment-variables} and @var{command} can be latent values,
meaning their actual value is obtained when the service is started rather than
when @code{make-process-constructor} is called (@pxref{Latent Values}).

When @var{input-port} is set, it refers to a port that is used as the standard
input of the created child process (@file{/dev/null} is used by default).
When @var{create-session?} is true, the child process creates a new session
with @code{setsid} and becomes its leader.  When true, @var{nice} must be an
integer between -20 and 20 specifying the @dfn{nice value} of this process and
its children (a higher nice value means the process is ``nicer'' and thus
scheduled less frequently).  When @var{selinux-context} is true, it is
installed as the raw SELinux context for the next exec.

The result of the procedure will be the @code{<process>} record representing
the child process.

When @var{pid-file} is true, it must be the name of a PID file associated with
the process being launched; the return value is the PID read from that file,
once that file has been created.  If @var{pid-file} does not show up in less
than @var{pid-file-timeout} seconds, the service is considered as failing to
start; when @var{pid-file-timeout} is false, the value of the
@code{pid-file-timeout} setting of the root service is used."
  ;; Type-check upfront for early error reporting.
  (check-argument-types (list-of-strings/latent? command)
                        (list-of-strings/latent? environment-variables)
                        (optional-integer? nice)
                        (optional-string? selinux-context))

  (lambda args
    (define (clean-up file)
      (when file
        (catch 'system-error
          (lambda ()
            (delete-file file))
          (lambda args
            (unless (= ENOENT (system-error-errno args))
              (apply throw args))))))

    (clean-up pid-file)

    (let* ((command (actual command))
           (pid (fork+exec-command command
                                   #:user user
                                   #:group group
                                   #:supplementary-groups supplementary-groups
                                   #:log-file log-file
                                   #:input-port input-port
                                   #:directory directory
                                   #:file-creation-mask file-creation-mask
                                   #:create-session? create-session?
                                   #:environment-variables
                                   (actual environment-variables)
                                   #:resource-limits resource-limits
                                   #:nice nice
                                   #:selinux-context selinux-context)))
      (if pid-file
          (match (read-pid-file pid-file
                                #:max-delay (or pid-file-timeout
                                                (default-pid-file-timeout))
                                #:validate-pid? #t)
            (#f
             ;; Send SIGTERM to the whole process group.
             (local-output (l10n "PID file '~a' did not show up; \
terminating process ~a.")
                           pid-file pid)
             (terminate-process pid SIGTERM #:group? #t)
             #f)
            ((? integer? actual-pid)
             (when (and (current-service)
                        (not (= pid actual-pid)))
               ;; Since this is a different process, explicitly monitor it.
               (monitor-service-process (current-service) actual-pid))
             (process actual-pid command)))
          (process pid command)))))

(define (make-forkexec-constructor command . rest)
  "Deprecated alias for @code{make-process-constructor}."
  (issue-deprecation-warning "The 'make-forkexec-constructor' procedure is \
deprecated; use 'make-process-constructor' instead.")
  (apply make-process-constructor command rest))

(define* (make-process-destructor #:optional (signal SIGTERM)
                                  #:key (grace-period
                                         (default-process-termination-grace-period)))
  "Return a procedure that sends @var{signal} to the process group of the PID
given as argument, where @var{signal} defaults to @code{SIGTERM}.  If the
process is still running after @var{grace-period} seconds, send it
@code{SIGKILL}.  The procedure returns once the process has terminated."
  (lambda (process . args)
    (define pid
      ;; For backward compatibility, accept receiving a PID rather than a
      ;; <process> record.
      (if (integer? process)
          process
          (process-id process)))

    ;; Terminate the process group PID belongs to.
    (let ((status (terminate-process pid signal
                                     #:group? #t
                                     #:grace-period grace-period)))
      (record-process-exit-status pid status)
      #f)))

(define (make-kill-destructor . args)
  (issue-deprecation-warning "The 'make-kill-destructor' procedure is \
deprecated; use 'make-process-destructor' instead.")
  (apply make-process-destructor args))

(define* (spawn-shell-command command #:key log-file)
  "Spawn @var{command} (a string) using the shell.

This is similar to Guile's @code{system} procedure but does not block while
waiting for the shell to terminate."
  (spawn-command (list (or (getenv "SHELL") "/bin/sh")
                       "-c" command)
                 #:directory (getcwd)
                 #:log-file log-file))

;; Produce a constructor that executes a command.
(define make-system-constructor
  (case-lambda*
    ((command #:key log-file)
     (lambda args
       (zero? (status:exit-val
               (spawn-shell-command command
                                    #:log-file log-file)))))
    (command
     (issue-deprecation-warning "Passing 'make-system-constructor' \
a rest list is now deprecated.")
     (make-system-constructor (string-concatenate command)))))

;; Produce a destructor that executes a command.
(define make-system-destructor
  (case-lambda*
    ((command #:key log-file)
     (lambda (ignored . args)
       (not (zero? (status:exit-val
                    (spawn-shell-command command
                                         #:log-file log-file))))))
    (command
     (issue-deprecation-warning "Passing 'make-system-destructor' \
a rest list is now deprecated.")
     (make-system-destructor (string-concatenate command)))))

(define (actual/safe value fallback)
  "Call @code{actual} on @var{value} and return the result, or return
@var{fallback} if an exception is thrown."
  (catch #t
    (lambda ()
      (actual value))
    (const fallback)))


;;;
;;; Inetd-style services.
;;;

;; Representation of an inetd-style service.
(define-record-type <inetd-service>
  (inetd-service endpoints sockets command)
  inetd-service?
  (endpoints   inetd-service-endpoints)
  (sockets     inetd-service-sockets)
  (command     inetd-service-command))

(define-record-type-serializer (inetd-service->sexp (service <inetd-service>))
  `(inetd-service (version 0)
                  (endpoints
                   ,(map endpoint->sexp (inetd-service-endpoints service)))
                  (sockets
                   ,(map fileno (inetd-service-sockets service)))
                  (command
                   ,(actual/safe (inetd-service-command service)
                                 '()))))

(define* (make-inetd-forkexec-constructor command connection
                                          #:key
                                          (user #f)
                                          (group #f)
                                          (supplementary-groups '())
                                          (directory (default-service-directory))
                                          (file-creation-mask #f)
                                          (create-session? #t)
                                          (environment-variables
                                           (default-environment-variables))
                                          (resource-limits '())
                                          (nice #f)
                                          (selinux-context #f))
  (lambda ()
    (define (child-thunk)
      ;; First restore the default handlers.
      (for-each (cut sigaction <> SIG_DFL) %precious-signals)

      ;; Unblock any signals that have been blocked by the parent process.
      (unblock-signals %precious-signals)

      (exec-command command
                    #:input-port connection
                    #:log-port connection
                    #:user user
                    #:group group
                    #:supplementary-groups supplementary-groups
                    #:directory directory
                    #:file-creation-mask file-creation-mask
                    #:create-session? create-session?
                    #:environment-variables
                    environment-variables
                    #:resource-limits resource-limits
                    #:nice nice
                    #:selinux-context selinux-context))

    (let ((pid (fork/monitor child-thunk)))
      (close-port connection)
      (process pid command))))

(define (inetd-variables server client)
  "Return environment variables that inetd would defined for a connection of
@var{client} to @var{server} (info \"(inetutils) Inetd Environment\")."
  (let ((family (sockaddr:fam server)))
    (if (memv family (list AF_INET AF_INET6))
        (list (string-append "TCPLOCALIP="
                             (inet-ntop family (sockaddr:addr server)))
              (string-append "TCPLOCALPORT="
                             (number->string (sockaddr:port server)))
              (string-append "TCPREMOTEIP="
                             (inet-ntop (sockaddr:fam client)
                                        (sockaddr:addr client)))
              (string-append "TCPREMOTEPORT"
                             (number->string (sockaddr:port client))))
        '())))

(define default-inetd-max-connections
  ;; Default maximum number of simultaneous connections for an inetd-style
  ;; service.
  (make-parameter 100))

(define* (make-inetd-constructor command endpoints
                                 #:key
                                 (service-name-stem
                                  (latent (match (actual command)
                                            ((program . _)
                                             (basename program)))))
                                 (requirements '())
                                 (max-connections
                                  (default-inetd-max-connections))
                                 (user #f)
                                 (group #f)
                                 (supplementary-groups '())
                                 (directory (default-service-directory))
                                 (file-creation-mask #f)
                                 (create-session? #t)
                                 (environment-variables
                                  (latent (default-environment-variables)))
                                 (resource-limits '())
                                 (nice #f)
                                 (selinux-context #f))
  "Return a procedure that opens sockets listening to @var{endpoints}, a list
of objects as returned by @code{endpoint}, and accepting connections in the
background.

Upon a client connection, a transient service running @var{command} is
spawned.  Only up to @var{max-connections} simultaneous connections are
accepted; when that threshold is reached, new connections are immediately
closed.

The remaining arguments are as for @code{make-process-constructor}."
  (define child-service-name
    (let ((counter 1))
      (lambda ()
        (define name
          (string->symbol
           (string-append (actual service-name-stem)
                          "-" (number->string counter))))
        (set! counter (+ 1 counter))
        name)))

  (define connection-count
    ;; Number of active connections.
    0)

  (define (handle-child-termination service pid status)
    (set! connection-count (- connection-count 1))
    (local-output (l10n "~a connection still in use after ~a termination."
                        "~a connections still in use after ~a termination."
                        connection-count)
                  connection-count (service-canonical-name service))
    (default-service-termination-handler service pid status))

  (define (spawn-child-service connection server-address client-address)
    (let* ((name    (child-service-name))
           (service (service
                      (list name)
                      #:requirement requirements
                      #:respawn? #f
                      #:transient? #t
                      #:start (make-inetd-forkexec-constructor
                               (actual command) connection
                               #:user user
                               #:group group
                               #:supplementary-groups
                               supplementary-groups
                               #:directory directory
                               #:file-creation-mask file-creation-mask
                               #:create-session? create-session?
                               #:environment-variables
                               (append (inetd-variables server-address
                                                        client-address)
                                       (actual environment-variables))
                               #:resource-limits resource-limits
                               #:nice nice
                               #:selinux-context selinux-context)
                      #:termination-handler handle-child-termination
                      #:stop (make-process-destructor))))
      (register-services (list service))
      (start-service service)))

  (define (accept-clients server-address sock)
    ;; Return a thunk that accepts client connections from SOCK.
    (lambda ()
      (let loop ()
        ;; When 'spawn-child-service' is called, another fiber can be
        ;; scheduled; if that fiber stops this service, SOCK gets closed by
        ;; the time a new iteration of the loop starts.
        (unless (port-closed? sock)
          (match (accept sock SOCK_CLOEXEC)
            ((connection . client-address)
             (if (>= connection-count max-connections)
                 (begin
                   (local-output
                    ;; TRANSLATORS: The string below will be rendered as
                    ;; "rejecting connection from 1.2.3.4" (an IP address) or
                    ;; "rejecting connection from local process" (when the
                    ;; client is connecting over a Unix-domain socket).
                    (l10n "Maximum number of ~a clients reached; \
rejecting connection from ~:[~a~;~*local process~].")
                    (socket-address->string server-address)
                    (= AF_UNIX (sockaddr:fam client-address))
                    (socket-address->string client-address))
                   (close-port connection))
                 (begin
                   (set! connection-count (+ 1 connection-count))
                   (local-output
                    ;; TRANSLATORS: See comment above.
                    (l10n "Accepted connection on ~a from ~:[~a~;~*local process~].")
                    (socket-address->string server-address)
                    (= AF_UNIX (sockaddr:fam client-address))
                    (socket-address->string client-address))

                   ;; On the Hurd, the file descriptor returned by 'accept4'
                   ;; inherits O_NONBLOCK from SOCK.  Clear it so the server
                   ;; gets a blocking socket (it doesn't hurt on Linux).
                   (fcntl connection F_SETFL
                          (logand (fcntl connection F_GETFL)
                                  (lognot O_NONBLOCK)))

                   (spawn-child-service connection
                                        server-address client-address))))))
        (loop))))

  (check-argument-types (list-of-strings/latent? command)
                        (list-of-endpoints? endpoints)
                        (list-of-symbols? requirements)
                        (integer? max-connections)
                        (list-of-strings/latent? environment-variables)
                        (optional-string? user)
                        (optional-string? group)
                        (optional-integer? nice)
                        (optional-string? selinux-context))

  (lambda args
    (let ((sockets (open-sockets endpoints)))
      (for-each (lambda (endpoint socket)
                  (spawn-fiber
                   (accept-clients (endpoint-address endpoint)
                                   socket)))
                endpoints sockets)
      (inetd-service endpoints sockets (actual command)))))

(define (make-inetd-destructor)
  "Return a procedure that terminates an inetd service."
  (lambda (service)
    (for-each close-port (inetd-service-sockets service))
    #f))


;;;
;;; systemd-style services.
;;;

;; Representation of an systemd-style service.
(define-record-type <systemd-service>
  (systemd-service endpoints sockets command)
  systemd-service?
  (endpoints   systemd-service-endpoints)
  (sockets     systemd-service-sockets)
  (command     systemd-service-command))

(define-record-type-serializer (systemd-service->sexp
                                (service <systemd-service>))
  `(systemd-service (version 0)
                    (endpoints
                     ,(map endpoint->sexp (systemd-service-endpoints service)))
                    (sockets
                     ,(map fileno (systemd-service-sockets service)))
                    (command
                     ,(actual/safe (systemd-service-command service)
                                   '()))))

(define (wait-for-readable ports)
  "Suspend the current task until one of @var{ports} is available for
reading."
  (perform-operation
   (apply choice-operation
          (map wait-until-port-readable-operation ports))))

(define* (make-systemd-constructor command endpoints
                                   #:key
                                   (lazy-start? #t)
                                   (user #f)
                                   (group #f)
                                   (supplementary-groups '())
                                   (log-file #f)
                                   (directory (default-service-directory))
                                   (file-creation-mask #f)
                                   (create-session? #t)
                                   (environment-variables
                                    (latent (default-environment-variables)))
                                   (resource-limits '())
                                   (nice #f)
                                   (selinux-context #f))
  "Return a procedure that starts @var{command}, a program and list of
argument, as a systemd-style service listening on @var{endpoints}, a list of
@code{<endpoint>} objects.

@var{command} is started on demand on the first connection attempt on one of
@var{endpoints} when @var{lazy-start?} is true; otherwise it is started as
soon as possible.  It is passed the listening sockets for @var{endpoints} in
file descriptors 3 and above; as such, it is equivalent to an @code{Accept=no}
@uref{https://www.freedesktop.org/software/systemd/man/systemd.socket.html,systemd
socket unit}.  The following environment variables are set in its environment:

@table @env
@item LISTEN_PID
It is set to the PID of the newly spawned process.

@item LISTEN_FDS
It contains the number of sockets available starting from file descriptor
3---i.e., the length of @var{endpoints}.

@item LISTEN_FDNAMES
The colon-separated list of endpoint names.
@end table

The remaining arguments are as for @code{make-process-constructor}.

This must be paired with @code{make-systemd-destructor}."
  ;; Type-check upfront for early error reporting.
  (check-argument-types (list-of-strings/latent? command)
                        (list-of-strings/latent? environment-variables)
                        (list-of-endpoints? endpoints)
                        (optional-string? selinux-context))

  (lambda args
    (let* ((ports     (open-sockets endpoints))
           (sockets   (map (lambda (endpoint socket)
                             (cons (endpoint-name endpoint) socket))
                           endpoints ports))
           (variables (list (string-append "LISTEN_FDS="
                                           (number->string (length sockets)))
                            (string-append "LISTEN_FDNAMES="
                                           (string-join
                                            (map endpoint-name endpoints)
                                            ":")))))
      (lambda (change-service-value)
        ;; Return SOCKETS now as the first running value of the service, and
        ;; spawn a fiber to eventually change the value to the PID of the
        ;; process, once started.
        (spawn-fiber
         (lambda ()
           (when lazy-start?
             (wait-for-readable ports))

           ;; Hand the child process blocking ports: it may not be ready to
           ;; handle EAGAIN & co.
           (for-each blocking-port ports)

           (local-output (l10n "Spawning systemd-style service ~a.")
                         (match (actual command)
                           ((program . _) program)))
           (let* ((command (actual command))
                  (pid (fork+exec-command command
                                          #:extra-ports ports
                                          #:user user
                                          #:group group
                                          #:supplementary-groups
                                          supplementary-groups
                                          #:log-file log-file
                                          #:directory directory
                                          #:file-creation-mask file-creation-mask
                                          #:create-session? create-session?
                                          #:environment-variables
                                          (append variables
                                                  (actual environment-variables))
                                          #:listen-pid-variable? #t
                                          #:resource-limits resource-limits
                                          #:nice nice
                                          #:selinux-context selinux-context)))
             ;; The process may have terminated already, so check before
             ;; updating service value.
             (when (catch-system-error (kill pid 0))
               (change-service-value (process pid command)))
             (for-each close-port ports))))

        (systemd-service endpoints ports command)))))

(define (make-systemd-destructor)
  "Return a procedure that terminates a systemd-style service as created by
@code{make-systemd-constructor}."
  (let ((destroy (make-process-destructor)))
    (match-lambda
      ((? process? process)
       (destroy process))
      ((? integer? pid)                           ;backward compatibility
       (destroy pid))
      ((? systemd-service? service)
       (for-each close-port (systemd-service-sockets service))
       #f))))




;;; Registered services.

;;; Perform actions with services:

(define fold-services
  (let ((reply (make-channel)))
    (lambda (proc init)
      "Apply @var{proc} to the registered services to build a result, and
return that result.  Works in a manner akin to @code{fold} from SRFI-1."
      (put-message (current-registry-channel)
                   `(service-list ,reply))
      (fold (match-lambda*
              (((name . service) result)
               (if (eq? name (service-canonical-name service))
                   (proc service result)
                   result)))
            init
            (get-message reply)))))

(define (for-each-service proc)
  "Call PROC for each registered service."
  (fold-services (lambda (service _)
                   (proc service)
                   *unspecified*)
                 *unspecified*))

(define (service-list)
  "Return the list of services currently defined.  Note: The order of the list
returned in unspecified."
  (fold-services cons '()))

(define (service-name-count)
  "Return the number of currently-registered service names."
  (let ((reply (make-channel)))
    (put-message (current-registry-channel)
                 `(service-name-count ,reply))
    (get-message reply)))

(define lookup-service
  (let ((reply (make-channel)))
    (lambda (name)
      "Return the service that provides @var{name}, @code{#f} if there is none."
      (put-message (current-registry-channel) `(lookup ,name ,reply))
      (get-message reply))))

(define (lookup-services name)
  "Deprecated.  Use @code{lookup-service} instead."
  (issue-deprecation-warning "The 'lookup-services' procedure is deprecated; \
use 'lookup-service' instead.")
  (match (lookup-service name)
    (#f '())
    (service (list service))))

(define waitpid*
  (lambda (what flags)
    "Like 'waitpid', and return (0 . _) when there's no child left."
    (catch 'system-error
      (lambda ()
        (waitpid what flags))
      (lambda args
        (if (memv (system-error-errno args) (list ECHILD EINTR))
            '(0 . #f)
            (apply throw args))))))

(define* (handle-SIGCHLD #:optional (signum SIGCHLD))
  "Handle SIGCHLD, possibly by respawning the service that just died, or
otherwise by updating its state."
  (let loop ()
    (match (waitpid* WAIT_ANY WNOHANG)
      ((0 . _)
       ;; Nothing left to wait for.
       #t)
      ((pid . status)
       ;; Let the process monitor handle it.
       (put-message (current-process-monitor)
                    `(handle-process-termination ,pid ,status))

       ;; As noted in libc's manual (info "(libc) Process Completion"),
       ;; loop so we don't miss any terminated child process.
       (loop)))))

(define-syntax-rule (boxed-errors exps ...)
  (catch #t
    (lambda ()
      (call-with-values
          (lambda ()
            exps ...)
        (lambda results
          (list 'success results))))
    (lambda args
      (list 'exception args))))

(define unboxed-errors
  (match-lambda
    (('success vals)
     (apply values vals))
    (('exception args)
     (apply throw args))))

(define (fork-with-blocked-signals child-thunk)
  "Fork a process that calls @var{child-thunk} and return its PID.  The child
starts with @code{%precious-signals} blocked, so that a signal it receives
before resetting their handlers does not run lead's handlers; the signal
mask of the parent is left unchanged."
  ;; Nothing between blocking and restoring can suspend the current fiber, so
  ;; the mask cannot leak to other fibers.
  (let ((previous (block-signals %precious-signals)))
    (match (catch 'system-error
             primitive-fork
             (lambda args
               (set-blocked-signals previous)
               (apply throw args)))
      (0
       (dynamic-wind
         (const #t)
         child-thunk
         (lambda ()
           (primitive-exit 127))))
      (pid
       (set-blocked-signals previous)
       pid))))

(define (process-monitor channel)
  "Run a process monitor that handles requests received over @var{channel}."
  (let loop ((waiters vlist-null))
    (match (get-message channel)
      (('handle-process-termination pid status)
       ;; Notify any waiters.
       (vhash-foldv* (lambda (waiter _)
                       ;; There might be dependencies among WAITERS.  To avoid
                       ;; a deadlock, since we cannot be sure we'd be waking
                       ;; them up in the right order, run 'put' in a fiber.
                       (spawn-fiber
                        (lambda ()
                          (put-message waiter status)))
                       #t)
                     #t pid waiters)

       ;; XXX: The call below is linear in the size of WAITERS, but WAITERS is
       ;; usually empty or small.
       (loop (vhash-fold (lambda (key value result)
                           (if (= key pid)
                               result
                               (vhash-consv key value result)))
                         vlist-null
                         waiters)))

      (('fork/monitor child-thunk termination-handler reply)
       ;; Atomically fork and register TERMINATION-HANDLER for the new
       ;; process.  Run CHILD-THUNK in the child process.  Send the result
       ;; (success and a PID, or exception) to REPLY.
       (loop (catch 'system-error
               (lambda ()
                 (let ((pid (fork-with-blocked-signals child-thunk)))
                   (put-message reply `(success (,pid)))
                   (let ((termination (make-channel)))
                     (spawn-fiber
                      (lambda ()
                        (termination-handler pid (get-message termination))))
                     (vhash-consv pid termination waiters))))
               (lambda args
                 (put-message reply `(exception ,args))
                 waiters))))

      (('spawn arguments service reply)
       ;; Spawn the command as specified by ARGUMENTS; send the spawn result
       ;; (PID or exception) to REPLY; send its exit status to REPLY when it
       ;; terminates.  This operation is atomic: the WAITERS table is updated
       ;; before termination of PID can possibly be handled.
       (let ((result (boxed-errors
                      ;; Set 'current-service' so the logger for that process
                      ;; can be attached to SERVICE.  Clear
                      ;; 'current-process-monitor' to avoid reentrant call.
                      (parameterize ((current-service service)
                                     (current-process-monitor #f))
                        (apply fork+exec-command arguments)))))
         (put-message reply result)
         (match result
           (('exception . _)
            (loop waiters))
           (('success (pid))
            (loop (vhash-consv pid reply waiters))))))

      (('await pid reply)
       ;; Await the termination of PID and send its status on REPLY.
       (if (and (catch-system-error (kill pid 0))
                (not (pseudo-process? pid)))
           (loop (vhash-consv pid reply waiters))
           (begin                             ;PID is gone or a pseudo-process
             ;; This might be a race condition (the caller thinks PID is up
             ;; when it's already dead) so log it.
             (local-output (l10n "Awaiting PID ~a, which is already gone.")
                           pid)
             (put-message reply 0)
             (loop waiters)))))))

(define spawn-process-monitor
  (essential-task-launcher 'process-monitor process-monitor))

(define current-process-monitor
  ;; Channel to communicate with the process monitoring fiber.
  (make-parameter #f))

(define (call-with-process-monitor thunk)
  (parameterize ((current-process-monitor (spawn-process-monitor)))
    (thunk)))

(define-syntax-rule (with-process-monitor exp ...)
  "Spawn a process monitoring fiber and evaluate @var{exp}... within that
context.  The process monitoring fiber is responsible for handling
@code{SIGCHLD} and generally dealing with process creation and termination."
  (call-with-process-monitor (lambda () exp ...)))

(define (start-command command . arguments)
  "Start a process executing @var{command}, as per @code{fork+exec-command}, but
immediately monitor its PID.  Return two values: its PID and a channel on
which its completion status will be sent."
  (let ((reply (make-channel)))
    (put-message (current-process-monitor)
                 `(spawn ,(cons command arguments) ,(current-service)
                         ,reply))
    (values (unboxed-errors (get-message reply))
            reply)))

(define (spawn-via-monitor arguments)
  (let ((reply (make-channel)))
    (put-message (current-process-monitor)
                 `(spawn ,arguments ,(current-service) ,reply))
    (unboxed-errors (get-message reply))
    (get-message reply)))

(define spawn-command
  (let ((warn-deprecated-form
         ;; In 0.9.3, this procedure took a rest list.
         (lambda ()
           (issue-deprecation-warning
            "This 'spawn-command' form is deprecated; use\
 (spawn-command '(\"PROGRAM\" \"ARGS\"...))."))))
    (case-lambda*
     ((command #:key
               (user #f)
               (group #f)
               (environment-variables (default-environment-variables))
               (directory (default-service-directory))
               (resource-limits '())
               (nice #f)
               (log-file #f)
               (selinux-context #f))
      "Like @code{system*}, spawn @var{command} (a list of strings) but do not block
while waiting for @var{program} to terminate.  Additionally accepts the same
keyword arguments as @code{fork+exec-command}: @code{#:user},
@code{#:directory}, and so on."
      (let ((command (if (string? command)
                         (begin
                           (warn-deprecated-form)
                           (list command))
                         command)))
        (if (current-process-monitor)
            (spawn-via-monitor
             (list command
                   #:user user #:group group
                   #:environment-variables environment-variables
                   #:directory directory
                   #:resource-limits resource-limits
                   #:nice nice
                   #:log-file log-file
                   #:selinux-context selinux-context))
            (let ((pid (fork+exec-command
                        command
                        #:user user #:group group
                        #:environment-variables environment-variables
                        #:directory directory
                        #:resource-limits resource-limits
                        #:nice nice
                        #:log-file log-file
                        #:selinux-context selinux-context)))
              (match (waitpid pid)
                ((_ . status) status))))))
     ((program . arguments)
      ;; The old form, which appeared in 0.9.3.
      (spawn-command (cons program arguments))))))

(define* (fork/monitor child-thunk #:optional
                       (service (current-service)))
  "Create a new process calling @var{child-thunk} and atomically start monitoring
it such that @var{service} will receive a notification whenever it terminates.
Return the PID of the new process.

The child process starts with @code{%precious-signals} blocked, since until
it restores their default handlers it would otherwise run lead's own
handlers for these signals.  @var{child-thunk} must restore the handlers and
unblock the signals before calling @code{exec}.  The signal mask of the caller
is left unchanged."
  (if (and service (current-process-monitor))
      (let* ((reply (make-channel))
             (handle-termination
              (cut handle-service-termination service <> <>)))
        (put-message (current-process-monitor)
                     `(fork/monitor ,child-thunk ,handle-termination
                                    ,reply))
        (unboxed-errors (get-message reply)))
      (fork-with-blocked-signals child-thunk)))

(define (monitor-service-process service pid)
  "Monitor process @var{pid} and notify @var{service} when it terminates."
  (assert (current-process-monitor))
  (let ((reply (make-channel)))
    (put-message (current-process-monitor)
                 `(await ,pid ,reply))
    (spawn-fiber
     (lambda ()
       (let ((status (get-message reply)))
         (handle-service-termination service pid status))))))

(define default-process-termination-grace-period
  ;; Default process termination "grace period" before we send SIGKILL.
  (make-parameter 5))

(define* (terminate-process pid signal
                            #:key
                            (group? #f)
                            (grace-period
                             (default-process-termination-grace-period)))
  "Send @var{signal} to @var{pid} or to its entire process group when
@var{group?} is true; wait for @var{pid} to terminate and return its exit
status.  If @var{pid} is still running @var{grace-period} seconds after
@var{signal} has been sent, send it @code{SIGKILL}."
  (assert (> pid 0))

  (let* ((pgid (and group?
                    ;; Don't assume that PID is a process group ID: that's not
                    ;; the case when using #:pid-file, where the process group
                    ;; ID is the PID of the process that "daemonized".
                    ;;
                    ;; However, when PID is gone, 'getpgid' returns ESRCH.  In
                    ;; that case, assume PID is a process group ID.
                    (or (catch-system-error (getpgid pid))
                        pid)))
         (target (if (and pgid (not (= pgid (getpgid 0)))) ;don't kill ourself
                     (- pgid)
                     pid))
         (reply (make-channel)))
    ;; Always await for PID, regardless of GROUP?.
    (put-message (current-process-monitor) `(await ,pid ,reply))
    (catch-system-error (kill target signal))

    (match (get-message* reply grace-period #f)
      (#f
       (local-output
        (l10n "Grace period of ~a seconds for process ~a is over; \
sending ~a SIGKILL.")
        grace-period pid target)
       (catch-system-error (kill target SIGKILL))
       (get-message reply))
      (status
       status))))

(define (handle-service-termination service pid status)
  "Handle the termination of the process @var{pid} associated with
@var{service}; @var{status} is the process's exit status as returned by
@code{waitpid}.  This procedure is called right after the process has
terminated."
  (put-message (service-control service)
               `(handle-termination ,pid ,status)))

(define (respawn-service serv)
  "Respawn a service that has stopped running unexpectedly. If we have
attempted to respawn the service a number of times already and it keeps dying,
then disable it."
  (define respawn-limit
    (service-respawn-limit serv))

  ;; Inhibit respawning when the root service is shutting down.
  (when (memq (service-status root-service) '(running starting))
    (if (and (respawn-service? serv)
             (not (respawn-limit-hit? (service-respawn-times serv)
                                      (car respawn-limit)
                                      (cdr respawn-limit))))
        (begin
          ;; Everything is okay, wait for a bit and restart it.
          (sleep (service-respawn-delay serv))

          ;; SERV might have been replaced or unloaded in the meantime so look
          ;; it up in the registry and restart that replacement, if any.
          (and=> (any lookup-service (service-provision serv))
                 (lambda (new)
                   (local-output (l10n "Respawning ~a.")
                                 (service-canonical-name serv))
                   (unless (eq? serv new)
                     ;; Terminate the controller of SERV since it's now
                     ;; unregistered and replaced.
                     (terminate-service-controller serv))
                   (record-service-respawn-time new)
                   (start-service new))))
        (begin
          (local-output (l10n "Service ~a has been disabled.")
                        (service-canonical-name serv))
          (when (respawn-service? serv)
            (local-output (l10n "  (Respawning too fast.)")))
          (disable-service serv)

          (when (transient-service? serv)
            (put-message (current-registry-channel) `(unregister (,serv)))
            (local-output (l10n "Transient service ~a terminated, now unregistered.")
                          (service-canonical-name serv)))))))

;; Add NEW-SERVICES to the list of known services.
(define register-services
  (let ((warn-deprecated-form
         ;; Up to 0.9.x, this procedure took a rest list.
         (lambda ()
           (issue-deprecation-warning
            "Passing 'register-services' services as a rest list is \
now deprecated."))))
   (case-lambda
     ((services)
      "Register @var{services} so that they can be looked up by name, for instance
when resolving dependencies.

Each name uniquely identifies one service.  If a service with a given name has
already been registered, arrange to have it replaced when it is next stopped.
If it is currently stopped, replace it immediately."
      (define (register-single-service new)
        (put-message (current-registry-channel) `(register ,new)))

      (let ((services (if (service? services)
                          (begin
                            (warn-deprecated-form)
                            (list services))
                          services)))
        (check-argument-types (list-of-services? services))
        (for-each register-single-service services)))
     (services
      (warn-deprecated-form)
      (register-services services)))))

(define (unregister-services services)
  "Remove all of @var{services} from the registry, stopping them if they are not
already stopped."
  (define stopped
    ;; Services actually stopped--possibly replacements of SERVICES.
    (filter-map (lambda (service)
                  (match (stop-service service)
                    ((head . _) head)
                    (() #f)))
                services))

  ;; Remove STOPPED from the registry.
  (put-message (current-registry-channel)
               `(unregister ,stopped))
  #t)

(define (deregister-service service-name)
  "For each string in SERVICE-NAME, stop the associated service if
necessary and remove it from the services table.  If SERVICE-NAME is
the special string 'all', remove all services except of 'root'.

This will remove a service either if it is identified by its canonical
name, or if it is the only service providing the service that is
requested to be removed."
  (let ((name (string->symbol service-name)))
    (cond ((eq? name 'all)
           ;; Stop and then unload every service.
           (unregister-services (delq root-service (service-list))))
          (else
           ;; Removing only one service.
           (let ((service (lookup-service* name)))
             ;; Are we removing a user service…
             (if (eq? (service-canonical-name service) name)
                 (local-output (l10n "Removing service '~a'...") name)
                 ;; or a virtual service?
                 (local-output
                  "Removing service '~a' providing '~a'..."
                  (service-canonical-name service) name))
             (unregister-services (list service))
             (local-output (l10n "Done.")))))))

(define (load-config file-name)
  (local-output (l10n "Loading ~a.") file-name)
  ;; Every action is protected anyway, so no need for a `catch'
  ;; here.  FIXME: What about `quit'?
  (load-in-user-module file-name))



;; The 'root' service.

(define (stop-service/guarded service)
  "Shut down a service, ignoring errors while stopping."
  (unless (eq? service root-service)
    (guard (c ((action-runtime-error? c)
               (local-output
                (l10n "Ignoring error while stopping ~a: ~s")
                (service-canonical-name service)
                (cons (action-runtime-error-key c)
                      (action-runtime-error-arguments c)))
               #f)
              (else
               (local-output
                (l10n "Ignoring unknown error while stopping ~a: ~s")
                (service-canonical-name service) c)
               #f))
      (stop-service service))))

(define (shutdown-services)
  "Shut down all the currently running services."
  ;; Note: Do not use 'for-each-service' since it introduces a continuation
  ;; barrier via 'hash-fold', thereby preventing the 'stop' method from
  ;; suspending via (@ (fibers) sleep), 'spawn-command', or similar.
  (for-each stop-service/guarded (service-list)))

(define (check-for-dead-services)
  "Poll each process that we expect to be running, and respawn any which have
unexpectedly stopped running. This procedure is used as a fallback on systems
where prctl/PR_SET_CHILD_SUBREAPER is unsupported."
  (define (process-exists? pid)
    (catch-system-error (kill pid 0) #t))

  (for-each-service (lambda (service)
                      (let ((running (service-running-value service)))
                        (when (and (process? running)
                                   (not (process-exists? (process-id running))))
                          (local-output (l10n "PID ~a (~a) is dead!")
                                        (process-id running)
                                        (service-canonical-name service))

                          ;; Tell the process monitor, which in turn will
                          ;; forward it to the service.  The status is
                          ;; unknown, since we could not call 'waitpid' on it,
                          ;; so provide an arbitrary value.  Terrible.
                          (put-message (current-process-monitor)
                                       `(handle-process-termination
                                         ,(process-id running)
                                         ,(ash 77 8))))))))

(define %post-daemonize-hook
  ;; Hook invoked after the 'daemonize' action in the child process.
  (make-hook))

(define %sensitive-environment-variable-rx
  ;; Environment variable names that commonly carry credentials.  These are
  ;; filtered out of the default service environment so that secrets present
  ;; in Lead's own environment are not inherited by every service it spawns.
  (make-regexp "(^|_)(TOKEN|SECRET|SECRETS|PASSWORD|PASSWD|API_KEY|PRIVATE_KEY|ACCESS_KEY|CREDENTIAL|CREDENTIALS)(_|=|$)"
               regexp/icase))

(define (environment-variable-name assignment)
  "Return the name part of ASSIGNMENT, an \"NAME=value\" string."
  (let ((index (string-index assignment #\=)))
    (substring assignment 0 (or index (string-length assignment)))))

(define (default-service-environment)
  "Return the current environment variables, minus ones that look like they
carry credentials and minus Lead's own socket variable.  Services that
genuinely need a secret can still be given one explicitly via
@code{#:environment-variables} or by changing this setting."
  (filter (lambda (assignment)
            (let ((name (environment-variable-name assignment)))
              (and (not (string=? name "LEAD_SOCKET"))
                   (not (regexp-exec %sensitive-environment-variable-rx
                                     name)))))
          (environ)))

(define root-service-settings
  ;; List of settings of the root service.
  (with-delayed-translation
    (list (setting 'default-environment-variables
                   &string-list

                   (default-service-environment)
                   #:documentation (l10n "Default \
environment variables for service processes."))
          (setting 'default-pid-file-timeout
                   &integer
                   5
                   #:documentation (l10n "Default timeout (seconds) \
when waiting for a PID file to appear.")))))

(define root-service
  (let-syntax ((G_ (syntax-rules ()
                     ;; This has the same effect as 'with-delayed-translation'
                     ;; but since there are uses of 'l10n' below that
                     ;; shouldn't be delayed, use a separate symbol for this.
                     ((_ str) str))))
    (service
     '(root lead)
     #:documentation
     (G_ "The root service is used to operate on lead itself.")
     #:requirement '()
     #:respawn? #f
     #:start (lambda args
	       (when (isatty? (current-output-port))
                 (display-version))
               (lambda (change-value)
                 (add-hook! %post-daemonize-hook
                            (lambda ()
                              (change-value (process (getpid) #f))))
                 (process (getpid) #f)))
     #:stop (lambda (unused . args)
	      (local-output (l10n "Exiting lead..."))
              (shutdown-services)
	      (quit))

     #:settings root-service-settings
     #:post-settings-change (const #t)

     ;; All actions here need to take care that they do not invoke any
     ;; user-defined code without catching `quit', since they are
     ;; allowed to quit, while user-supplied code shouldn't be.
     #:actions
     (append setting-actions
             (actions
              (help
               (G_ "Show the help message for the 'root' service.")
               (lambda _
                 ;; A rudimentary attempt to have 'herd help' return something
                 ;; sensible.
                 (G_ "\
This is the help message for the 'root' service of the Lead.  The 'root'
service is used to control the Lead itself and it supports several
actions.  For instance, running 'herd status root' shows information about the
Lead, and running 'herd status' returns a summary of each service.

Try 'herd doc root list-actions' to see the list of available actions.
Run 'info lead' to access the user manual.")))

              (status
               (G_ "Return an s-expression showing information about all the services.
Clients such as 'herd' can read it and format it in a human-readable way.")
               (lambda (running)
                 ;; Return the list of services.
                 (service-list)))

              ;; Halt.
              (halt
               (G_ "Halt the system.")
               (lambda (running)
                 (catch 'quit
                   (cut stop-service root-service)
                   (lambda (key)
                     (local-output (l10n "Halting..."))
                     (halt)))))
              ;; Power off.
              (power-off
               (G_ "Halt the system and turn it off.")
               (lambda (running)
                 (catch 'quit
                   (cut stop-service root-service)
                   (lambda (key)
                     (local-output (l10n "Shutting down..."))
                     (power-off)))))

              (kexec
               (G_ "Reboot the system and run kexec.")
               (lambda (running)
                 (cond ((not (kexec-supported?))
                        (local-output
                         (l10n "Rebooting with kexec is not supported; \
doing nothing.")))
                       ((not (kexec-loaded?))
                        (local-output
                         (l10n "No kexec image loaded; doing nothing.")))
                       (else
                        (catch 'quit
                          (cut stop-service root-service)
                          (lambda (key)
                            (local-output (l10n "Rebooting with kexec..."))
                            (catch 'system-error
                              reboot-kexec
                              (lambda args
                                ;; Something went wrong but it's too late to roll back
                                ;; so reboot normally.
                                (local-output (l10n "Failed to reboot with kexec: ~a")
                                              (strerror (system-error-errno args)))
                                (reboot)))))))))

              ;; Evaluate arbitrary code.
              (load
               (G_ "Load the Scheme code from FILE into lead.
This is potentially dangerous.  You have been warned.")
               (lambda (running file-name)
                 (load-config file-name)))
              (eval
               (G_ "Evaluate the given Scheme expression into the lead.
This is potentially dangerous, be careful.")
               (lambda (running str)
                 (let ((exp (call-with-input-string str read)))
                   (local-output (l10n "Evaluating user expression ~a.")
                                 (call-with-output-string
                                   (lambda (port)
                                     (truncated-print exp port #:width 50))))
                   (eval-in-user-module exp))))

              ;; Unload a service
              (unload
               (G_ "Unload the service identified by SERVICE-NAME or all services
except for 'root' if SERVICE-NAME is 'all'.  Stop services before
removing them if needed.")
               (lambda (running service-name)
                 (deregister-service service-name)))
              (reload
               (G_ "Unload all services, then load from FILE-NAME into lead.  This
is potentially dangerous.  You have been warned.")
               (lambda (running file-name)
                 (and (deregister-service "all")  ; unload all services
                      (load-config file-name))))  ; reload from FILE-NAME
              ;; Go into the background.
              (daemonize
               (G_ "Go into the background.  Be careful, this means that a new
process will be created, so lead will not get SIGCHLD signals anymore
if previously spawned children terminate.  Therefore, this action should
usually only be used (if at all) *before* children get spawned for which
we want to receive these signals.")
               (lambda (running)
                 (cond ((currently-dry-run?)
                        (local-output
                         (l10n "The lead process would daemonize (dry run).")))
                       ((= 1 (getpid))
                        (local-output (l10n "Running as PID 1, so not daemonizing.")))
                       ((fold-services (lambda (service found?)
                                         (or found?
                                             (and (service-running? service)
                                                  (not (eq? service root-service)))))
                                       #f)
                        (local-output
                         (l10n "Services already running, so not daemonizing."))
                        #f)
                       (else
                        (local-output (l10n "Daemonizing..."))

                        ;; Tell the 'primitive-fork' replacement installed by
                        ;; (lead) that it must preserve the replacement bindings
                        ;; for 'sleep', 'system*', etc.
                        (if (zero? (primitive-fork #:preserve-replacement-bindings? #t))
                            (let ((null (open-fdes "/dev/null" O_RDWR)))
                              (catch-system-error (prctl PR_SET_CHILD_SUBREAPER 1))
                              (setsid)       ;detach from controlling terminal
                              (run-hook %post-daemonize-hook)
                              (local-output (l10n "Now running as process ~a.")
                                            (getpid))
                              (dup2 null 0)
                              (dup2 null 1)
                              (dup2 null 2)
                              (when (> null 2) (close-fdes null))
                              #t)
                            (primitive-exit 0))))))
              ;; Restart it - that does not make sense, but
              ;; we're better off by implementing it due to the
              ;; default action.
              (restart
               (G_ "This does not work for the 'root' service.")
               (lambda (running)
	         (local-output (l10n "You must be kidding.")))))))))

(define default-environment-variables
  ;; The default list of environment variable name/value pairs that should be
  ;; set when starting a service.
  (service-setting->procedure root-service 'default-environment-variables))

(define default-pid-file-timeout
  ;; Maximum number of seconds to wait for a PID file to show up.
  (service-setting->procedure root-service 'default-pid-file-timeout))
