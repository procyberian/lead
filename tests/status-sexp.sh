# PSD Lead --- Test status sexps.
# Copyright © 2016, 2023-2026 Ludovic Courtès <ludo@gnu.org>
#
# This file is part of the PSD Lead.
#
# The PSD Lead is free software; you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 3 of the License, or (at
# your option) any later version.
#
# The PSD Lead is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with the PSD Lead.  If not, see <https://www.gnu.org/licenses/>.

lead --version
herd --version

. lib.sh

socket="t-socket-$$"
conf="t-conf-$$"
log="t-log-$$"
pid="t-pid-$$"
client="t-sexp-client-$$"

herd="herd -s $socket"

trap "cat $log || true; rm -f $socket $conf $stamp $log $client;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

cat > "$conf"<<EOF
(default-respawn-delay 1)

(register-services
 (list (service
         '(foo)
         #:start (const 'abc)
         #:stop  (const #f)
         #:documentation "Foo!"
         #:respawn? #t)
       (service
         '(bar)
         #:requirement '(foo)
         #:start (const 'up-and-running)
         #:stop  (const #f)
         #:documentation "Bar!"
         #:respawn? #f)))

(start-service (lookup-service 'foo))
EOF

rm -f "$pid"
lead -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &

# Wait till it's ready.
wait_for_file "$pid"

lead_pid="`cat $pid`"

kill -0 $lead_pid
test -S "$socket"

# Code to fetch service status info.
fetch_status="
  (let ((sock (open-connection \"$socket\")))
    (write-command (lead-command 'status 'root) sock)
    (read sock))"

# Get the full command line of the lead process.  When running under
# transparent emulation through Linux binfmt_misc and QEMU, argv[0] is
# 'qemu-CPU' but the emulated process does not see that when reading its own
# /proc/self/cmdline.  Thus, to avoid that discrepancy which would lead to a
# test failure, strip it with the first 'sed' below.
lead_command="
  $(cat /proc/$lead_pid/cmdline \
    | xargs -0 \
    | sed -e's,^[[:graph:]]\+/qemu-[[:graph:]]\+ [[:graph:]]\+ ,,g' \
    | sed -e's/ /" "/g ; s/^/"/; s/$/"/')"

# What 'environ' returns for the 'lead' process: the only thing that needs
# to be changed is the '_' environment variable when using Bash.  Set
# 'GUILE_JIT_THRESHOLD' on AArch64 because that's what the 'lead' binary
# currently does there.
default_environment_variables="\
  $($GUILE -c '(unless (string-null? "'$BASH_VERSION'")
                 (setenv "_" "'$(command -v lead)'"))
               (when (string-prefix? "aarch64" %host-type)
                 (setenv "GUILE_JIT_THRESHOLD" "-1"))
               (use-modules (ice-9 regex))
               (define rx
                 (make-regexp "(_|^)(TOKEN|SECRET|SECRETS|PASSWORD|PASSWD|API_KEY|PRIVATE_KEY|ACCESS_KEY|CREDENTIAL|CREDENTIALS)(_|=|$)"
                              regexp/icase))
               (define (variable-name assignment)
                 (car (string-split assignment #\=)))
               (write (filter (lambda (assignment)
                                (let ((name (variable-name assignment)))
                                  (and (not (string=? name "LEAD_SOCKET"))
                                       (not (regexp-exec rx name)))))
                              (environ)))')"

root_service_sexp="
   (service (version 0)
      (provides (root lead))
      (requires ())
      (respawn? #f)
      (docstring \"The root service is used to operate on lead itself.\")
      (enabled? #t)
      (running (process (version 0)
                        (id $lead_pid)
                        (command ($lead_command))))
      (conflicts ())
      (last-respawns ())
      (status-changes ((running . 0) (starting . 0)))
      (startup-failures ())
      (status running)
      (one-shot? #f)
      (transient? #f)
      (respawn-limit (5 . 7))
      (respawn-delay 0.1)
      (actions (set get reset
         help status halt power-off kexec load eval unload reload daemonize restart))
      (exit-statuses ())
      (recent-messages ())
      (log-files (\"$PWD/$log\"))
      (pending-replacement? #f)
      (settings
        ((setting (name default-environment-variables)
                  (type string-list)
                  (default $default_environment_variables)
                  (value $default_environment_variables)
                  (documentation \"Default environment variables for service processes.\"))
         (setting (name default-pid-file-timeout)
                  (type integer)
                  (default 5)
                  (value 5)
                  (documentation
                    \"Default timeout (seconds) when waiting for a PID file to appear.\")))))"

# Define a helper procedure that resets timestamps in the 'status-changes'
# property to make it easier to compare them.
define_canonicalize="
(define (reset-timestamps service)
  (match service
    (('service version properties ...)
     (cons* 'service version
            (map (match-lambda
                   (('status-changes alist)
                    (list 'status-changes
                          (map (match-lambda
                                 ((status . _)
                                  (cons status 0)))
                               alist)))
                   (prop prop))
                 properties)))))

(define (remove-messages service)
  (match service
    (('service version properties ...)
     (cons* 'service version
            (map (match-lambda
                   (('recent-messages _)
                    '(recent-messages ()))
                   (prop prop))
                 properties)))))

(define canonicalize-service-sexp
  (compose reset-timestamps remove-messages))
"

"$GUILE" -c "
(use-modules (lead comm) (srfi srfi-1) (ice-9 match))

$define_canonicalize

(exit
 (match $fetch_status
   (('reply _ ('result (services)) ('error #f) ('messages ()))
    (lset= equal?
           (pk 'ACTUAL (map canonicalize-service-sexp services))
           '($root_service_sexp
             (service (version 0)
               (provides (foo)) (requires ())
               (respawn? #t) (docstring \"Foo!\")
               (enabled? #t) (running abc) (conflicts ())
               (last-respawns ())
               (status-changes ((running . 0) (starting . 0)))
               (startup-failures ())
               (status running)
               (one-shot? #f) (transient? #f)
               (respawn-limit (5 . 7)) (respawn-delay 1)
               (actions ())
               (exit-statuses ())
	       (recent-messages ())
	       (log-files ())
	       (pending-replacement? #f)
	       (settings ()))
             (service (version 0)
               (provides (bar)) (requires (foo))
               (respawn? #f) (docstring \"Bar!\")
               (enabled? #t) (running #f) (conflicts ())
               (last-respawns ())
               (status-changes ())
               (startup-failures ())
               (status stopped)
               (one-shot? #f) (transient? #f)
               (respawn-limit (5 . 7)) (respawn-delay 1)
               (actions ())
               (exit-statuses ())
               (recent-messages ())
	       (log-files ())
	       (pending-replacement? #f)
	       (settings ())))))))
"

# The 'start' command should return the service sexp on success.
"$GUILE" -c "
(use-modules (lead comm) (srfi srfi-1) (ice-9 match))

$define_canonicalize

(define (start name)
  ;; Start service NAME.
  (let ((sock (open-connection \"$socket\")))
    ;; Send a command as version (0) so we don't have to deal
    ;; with (stream ...) messages.
    (write-command (lead-command 'start name #:version '(0))
                   sock)
    (read sock)))

(exit
 (match (start 'bar)
   (('reply _ ('result service) ('error #f) ('messages (_)))
    (equal? (canonicalize-service-sexp service)
            '(service (version 0)
               (provides (bar)) (requires (foo))
               (respawn? #f) (docstring \"Bar!\")
               (enabled? #t) (running up-and-running) (conflicts ())
               (last-respawns ())
               (status-changes ((running . 0) (starting . 0)))
               (startup-failures ())
               (status running)
               (one-shot? #f) (transient? #f)
               (respawn-limit (5 . 7)) (respawn-delay 1)
               (actions ())
               (exit-statuses ())
	       (recent-messages ())
	       (log-files ())
	       (pending-replacement? #f)
	       (settings ()))))))
"

# Make sure we get an 'error' sexp when querying a nonexistent service.
"$GUILE" -c "
(use-modules (lead comm) (ice-9 match))

(match (let ((sock (open-connection \"$socket\")))
         (write-command (lead-command 'status 'does-not-exist) sock)
         (read sock))
  (('reply _ ...
    ('error ('error _ 'service-not-found 'does-not-exist))
    ('messages ()))
   #t)
  (x
   (pk 'wrong x)
   (exit 1)))"

# Unload everything and make sure only 'root' is left.
$herd unload root all

"$GUILE" -c "
(use-modules (lead comm) (ice-9 match))

$define_canonicalize

(exit
  (equal? (match $fetch_status
            (('reply version ('result ((service))) rest ...)
             (cons* 'reply version
                     (list 'result
                            (list (list (canonicalize-service-sexp service))))
                     rest)))
          '(reply
            (version 0)
            (result (($root_service_sexp)))
            (error #f) (messages ()))))"

cat > "$client" <<EOF
#!$GUILE --no-auto-compile
!#
;; -*- coding: utf-8 -*-
(use-modules (lead comm) (ice-9 match))

;; Make sure commands are written and read as UTF-8.
(let ((sock (open-connection "$socket")))
  (write-command (lead-command '😓 'root) sock)
  (match (read sock)
    ((quasiquote (reply (version 0) (result #f)
                        (error (error (version 0) action-not-found 😓 root))
                        (messages ())))
     (= (string-length "😓") 1))))
EOF

chmod +x "$client"
"$client"

# Since output is streamed, 'herd' should display the "STREAMED!" message
# immediately, before 'sleep' has completed.  Pad the message with more than
# can fit in a pipe to make sure 'herd' gets EPIPE when 'head' terminates.
$herd eval root \
      '(begin (display "STREAMED!\n\n") (display (make-string PIPE_BUF #\a)) (newline) (sleep 1000))' | \
    head -2 | grep ^STREAMED

$herd stop root

test -f "$log"
