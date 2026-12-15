;; repl.scm -- Read-eval-print loop.
;; Copyright (C) 2023-2024, 2026 Ludovic Courtès <ludo@gnu.org>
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

(define-module (lead service repl)
  #:use-module (lead service)
  #:use-module (lead support)
  #:use-module ((lead comm) #:select (open-server-socket))
  #:use-module (fibers)
  #:use-module (fibers channels)
  #:use-module (fibers io-wakeup)
  #:autoload   (system repl common) (make-repl repl-option-set!)
  #:autoload   (system repl repl) (run-repl)
  #:use-module (ice-9 match)
  #:export (default-repl-socket-file
            repl-service))

(define (spawn-child-service client id)
  "Register and start a new service that runs a REPL on @var{client}, a
socket.  Use @var{id} to create the service name."
  (letrec* ((name  (string->symbol
                    (string-append "repl-client-"
                                   (number->string id))))
            (child (service
                     (list name)
                     #:transient? #t
                     #:start (lambda ()
                               (spawn-fiber
                                (lambda ()
                                  (run-client-repl child client)))
                               client)
                     #:stop (lambda (client)
                              (close-port client)
                              #f))))
    (register-services (list child))
    (start-service child)))

(define* (run-repl-service socket)
  (let loop ((client-id 1))
    (match (accept socket (logior SOCK_NONBLOCK SOCK_CLOEXEC))
      ((client . client-address)
       ;; TRANSLATORS: "REPL" stands for "read-eval-print loop".
       (local-output (l10n "Accepting REPL connection.")
                     client-address)
       (spawn-child-service client client-id)
       (loop (+ client-id 1)))
      (_ #f))))

(define (spawn-repl-service socket)
  "Spawn a REPL service that accepts connection on @var{socket}."
  (spawn-fiber
   (lambda ()
     (run-repl-service socket)))
  #t)

(define user-module
  (let ((module (resolve-module '(lead-user) #f #f #:ensure #t)))
    (beautify-user-module! module)
    (module-set! module 'sleep (@ (fibers) sleep)) ;avoid that pitfall
    module))

(define (start-repl-without-debugger)
  "Start a REPL that doesn't enter the debugger when an exception is thrown."
  (let ((repl (make-repl (current-language) #f)))
    (repl-option-set! repl 'on-error 'backtrace)
    (run-repl repl)))

(define (run-client-repl service client)
  "Return a REPL on @var{client}, a socket.  When the REPL terminates or
crashes, stop @var{service}."
  (catch #t
    (lambda ()
      (parameterize ((current-input-port client)
                     (current-output-port client)
                     (current-error-port client)
                     (current-warning-port client))
        (save-module-excursion
         (lambda ()
           (set-current-module user-module)
           (with-fluids ((*repl-stack* '()))
             ;; The default REPL behavior is to enter the debugger upon error.
             ;; This is great but it's not always possible in a Fibers context
             ;; because there might be continuation barriers such as C frames
             ;; on the stack.  Thus, to be on the safe side, do not start the
             ;; debugger upon error.  See
             ;; <https://lists.gnu.org/archive/html/guix-devel/2024-01/msg00064.html>.
             (start-repl-without-debugger))))))
    (lambda args
      (local-output (l10n "Uncaught REPL exception: ~s.") args)))
  (stop-service service))

(define default-repl-socket-file
  ;; Default socket file for the REPL.
  (make-parameter (string-append default-socket-dir "/repl")))

(define* (repl-service #:optional
                       (socket-file (default-repl-socket-file)))
  "Return a REPL service that listens to @var{socket-file}."
  (with-delayed-translation
    (service
     '(repl)
     #:documentation (l10n "Run a read-eval-print loop (REPL).")
     #:requirement '()
     #:start (lambda args
               ;; A REPL gives arbitrary code execution, so make sure its
               ;; socket directory is private unless the user explicitly
               ;; opted out of secure socket setup.
               (verify-dir (dirname socket-file)
                           #:secure? (current-socket-directory-secure?))
               (catch-system-error (delete-file socket-file))
               (let ((socket (open-server-socket socket-file)))
                 (spawn-repl-service socket)
                 socket))
     #:stop (lambda (socket)
              (close-port socket)
              #f))))
