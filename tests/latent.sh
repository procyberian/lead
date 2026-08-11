# GNU Shepherd --- Test use of latent values for environment variables.
# Copyright © 2026 Ludovic Courtès <ludo@gnu.org>
#
# This file is part of the GNU Shepherd.
#
# The GNU Shepherd is free software; you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 3 of the License, or (at
# your option) any later version.
#
# The GNU Shepherd is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with the GNU Shepherd.  If not, see <https://www.gnu.org/licenses/>.

shepherd --version
herd --version

. lib.sh

socket="t-socket-$$"
conf="t-conf-$$"
log="t-log-$$"
stamp="$PWD/t-stamp-$$"
pid="t-pid-$$"

herd="herd -s $socket"

trap "cat $log || true; rm -f $socket $conf $log; rmdir $stamp || true;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

cat > "$conf" <<EOF
(register-services
 (list (service
	 '(setenv)
	 #:start (lambda () (setenv "EXAMPLE_VARIABLE" "foo"))
	 #:stop (const #f)
	 #:respawn? #f)
       (service
         (list (string->symbol "$GUILE"))
         #:start (make-process-constructor
                   ;; Build up the command name from the service name.
                   ;; It's just an example, don't try this at home!
                   (latent (list (symbol->string
                                  (service-canonical-name (current-service)))
                                 "-c" "(sleep 1000)")))
         #:stop (make-process-destructor))
       (service
	 '(latent-environment)
         #:requirement '(setenv)
	 #:start (make-process-constructor
                  '("$GUILE" "-c"
                    "(when (equal? (getenv \"EXAMPLE_VARIABLE\") \"foo\") (mkdir \"$stamp\")) (sleep 500)")
                  #:environment-variables
                  (latent (list (string-append "EXAMPLE_VARIABLE="
                                               (getenv "EXAMPLE_VARIABLE")))))
	 #:stop (make-process-destructor)
	 #:respawn? #f)))
EOF

unset EXAMPLE_VARIABLE
rm -f "$pid" "$stamp"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &
wait_for_file "$pid"

# If the service sees the environment variable, it creates $stamp.
$herd start latent-environment
within_seconds 30 "test -d $stamp"

$herd start "$GUILE"
pid="$($herd status "$GUILE" | grep "PID: [0-9]\+" \
  | sed -e's/^.* \([0-9]\+\)$/\1/g')"
kill -0 "$pid"

