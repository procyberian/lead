# GNU Shepherd --- Test the transient service maker.
# Copyright © 2024-2026 Ludovic Courtès <ludo@gnu.org>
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
service_log="t-service-log-$$"
pid="t-pid-$$"

herd="herd -s $socket"

trap "cat $log || true; rm -f $socket $conf $log $service_log;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

cat > "$conf"<<EOF
(use-modules (shepherd service transient))
(register-services (transient-service))
EOF

rm -f "$pid"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &

# Wait till it's ready.
wait_for_file "$pid"

shepherd_pid="`cat $pid`"

insist ()
{
    "$@" || { sleep 0.5; insist "$@"; }
}

$herd status transient

$herd spawn transient pwd
default_service_directory="$($herd eval root \
  '(begin (display (default-service-directory)) (newline))' | grep ^/)"
insist grep "pwd.* $default_service_directory" "$log"

$herd spawn transient pwd -d /
insist grep "pwd.* /$" "$log"

$herd spawn transient pwd -d "$PWD"
insist grep "pwd.* $PWD" "$log"

rm -f "$service_log"
$herd spawn transient -E FOO=bar --log-file="$service_log" -- $SHELL -c 'env; echo DONE'
insist grep "FOO=bar" "$service_log" # Does '-E' have an effect?
insist grep ' DONE$' "$service_log" # Is everything up to the last line logged?

$herd spawn transient -N sleeper -- sleep 120
$herd status sleeper
$herd status sleeper | grep running
$herd stop sleeper
$herd status sleeper && false

$herd spawn transient -E "LINE=Where's the newline?" \
      -- "$SHELL" -c 'echo -n "$LINE"'
eventually "$herd status root -n 10 | grep \"Where's the newline\""
grep "Where's the newline" "$log"

$herd stop root
