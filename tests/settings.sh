# GNU Shepherd --- Test access and use of service settings.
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
endpoint="$PWD/t-endpoint-$$"

herd="herd -s $socket"

trap "cat $log || true; rm -f $socket $conf $log $endpoint; rmdir $stamp || true;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

cat > "$conf" <<EOF
(use-modules (shepherd settings))

(register-services
 (list (service
         '(print)
         #:start (make-process-constructor
                   (latent
                    (list "$SHELL"
                          (string-append "-c"
                                         (or (service-setting-value 'flags) ""))
                          (string-append "echo '"
                                         (service-setting-value 'greeting)
                                         "'; exec sleep "
                                         (number->string
                                          (service-setting-value 'duration))))))
         #:stop (make-process-destructor)
         #:settings (list (setting 'greeting &string "Hello, world!")
                          (setting 'flags &optional-string #f)
                          (setting 'duration &integer 100)))
       (service
         '(latent-systemd)
         #:start (make-systemd-constructor
                  (latent (list "$SHELL" "-c" (service-setting-value 'command)))
                  (list (endpoint (make-socket-address AF_UNIX "$endpoint"))))
         #:stop (make-systemd-destructor)
         #:settings (list (setting 'command &string "true")))
       (service
         '(default-environment)
         #:start (make-process-constructor
                   (list "$SHELL" "-c"
                         "$(type -P env); exec $(type -P sleep) 100"))
         #:stop (make-process-destructor))))
EOF

rm -f "$pid" "$stamp"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &
wait_for_file "$pid"

$herd start print
eventually "grep 'Hello, world' '$log'"
case "$($herd get print greeting)" in
    *"Hello, world"*) true;;
    *) false;;
esac

if $herd set print does-not-exist 123; then false; else true; fi
$herd set print does-not-exist 123 2>&1 | \
    grep "does-not-exist: unknown"

$herd set print greeting "Saluton, mondo"
eventually "grep 'Saluton, mondo' '$log'"

$herd status print | grep "greeting.*Saluton"
$herd status print | grep "duration.*100"

$herd set print duration whatever && false
$herd set print duration 3.14 && false

# Set the duration to one second, after which it will stop.
$herd set print duration 1
within_seconds 5 "$herd status print | grep stopped"
$herd enable print

# Changing settings while the service is stopped should not cause it to be
# started.
$herd set print greeting 'Bon dia a tot el mon!'
$herd set print duration 42
$herd status print | grep stopped
$herd get print greeting | grep 'Bon dia'

# Settings aren't lost when it starts.
$herd start print
eventually "grep 'Bon dia' '$log'"

# Try the "optional string" setting.
test $($herd get print flags) = '#f'
$herd set print flags x
test $($herd get print flags) = '"x"'
eventually "grep '+ echo.*Bon dia' '$log'"
eventually "grep '+ exec sleep' '$log'"
$herd set print flags		# clear it
test $($herd get print flags) = '#f'

$herd stop print

# Reset settings to their default values.
$herd reset print
test $($herd get print duration) -eq 100
$herd get print greeting | grep "Hello, world"

# Change the 'default-environment-variables' setting; this should affect
# newly-spawned processes.
$herd set root default-environment-variables PATH=/nowhere ANSWER=42
$herd start default-environment
eventually "grep 'PATH=/nowhere' '$log'"
eventually "grep 'ANSWER=42' '$log'"
$herd stop default-environment

# Make sure the command, despite being latent, is properly transmitted over
# the wire.
$herd start latent-systemd
$herd status latent-systemd | grep "Command: .* -c true"
$herd set latent-systemd command false
$herd status latent-systemd | grep "Command: .* -c false"
