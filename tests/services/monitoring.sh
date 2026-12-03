# GNU Shepherd --- Test monitoring service.
# Copyright © 2023, 2026 Ludovic Courtès <ludo@gnu.org>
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
pid="t-pid-$$"

herd="herd -s $socket"

trap "cat $log || true;
      rm -f $socket $conf $log;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

cat > "$conf" <<EOF
(use-modules (shepherd service monitoring))

(register-services (list (monitoring-service)))
EOF

rm -f "$pid" "$log"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &

# Wait till it's ready.
wait_for_file "$pid"

$herd start monitoring
$herd status monitoring | grep running

within_seconds 10 "grep 'heap:' '$log'"

$herd log monitoring
$herd log monitoring | grep "heap:"
$herd log monitoring | grep "service names: 3"
$herd set monitoring period 2
$herd status monitoring | grep "period .*2"

$herd set monitoring period not-a-number && false

# Dump stats as CSV for the 'root' service.  There should be several samples.
$herd dump monitoring root | head -1 | grep virtual-memory-size

if [ -f /proc/self/stat ]; then
    test $($herd dump monitoring root | wc -l) -gt 1
    $herd dump monitoring root | tail -1 | grep -E '[0-9]+,[0-9]+'
else
    echo "operating system $(uname) does not support /proc/PID/stat" >&2
    echo "skipping part of the test" >&2
fi

# Since 'monitoring' is not backed by a process, its stats should be empty.
test $($herd dump monitoring monitoring | wc -l) -le 1

$herd stop monitoring
$herd status monitoring | grep "stopped"
