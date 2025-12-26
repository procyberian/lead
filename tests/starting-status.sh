# GNU Shepherd --- Test the "starting" status.
# Copyright © 2022-2023, 2025 Ludovic Courtès <ludo@gnu.org>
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
confdir="t-confdir-$$"
datadir="t-datadir-$$"
log="t-log-$$"
stamp="t-stamp-$$"
pid="t-pid-$$"

herd="herd -s $socket"

trap "cat $log || true; rm -f $socket $conf $stamp $log;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

cat > "$conf" <<EOF
(register-services
 (list (service
	 '(test)
	 #:start (lambda _
		   (let loop ((n 30))
		     (if (or (file-exists? "$stamp") (zero? n))
			 (> n 0)
			 (begin
			   ((@ (fibers) sleep) 1)
			   (loop (- n 1))))))
	 #:stop  (lambda _
		   (delete-file "$stamp"))
	 #:respawn? #f)))
EOF

rm -f "$pid" "$stamp"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &

# Wait till it's ready.
wait_for_file "$pid"

shepherd_pid="`cat $pid`"

$herd start test &
herd_pid=$!

$herd status
eventually "$herd status | grep ' ^ test'"
$herd status test
$herd status test | grep starting

$herd start test &
herd_pid2=$!
sleep 1
kill -0 "$herd_pid"
kill -0 "$herd_pid2"

# Trigger actual service start.
touch "$stamp"

# Make sure the service is marked as "started" soon shortly after.
within_seconds 10 "$herd status test | grep running"

# Make sure the 'herd' processes terminated.
wait "$herd_pid"
wait "$herd_pid2"

$herd stop test
test -f "$stamp" && false

test $(grep "Starting service test" "$log" | wc -l) = 1

# Now, once 'test' is stopped, start it.  While it is being started, attempt
# to stop it: this should do nothing until it has started.  Cause it to start,
# and check that the 'herd start' and 'herd stop' processes have completed,
# and that it has stopped.

echo "Now trying to stop a service in 'starting' state."
$herd start test &
herd_start_pid=$!

eventually "$herd status test | grep starting"

$herd stop test &
herd_stop_pid1=$!
$herd stop test &
herd_stop_pid2=$!

for i in $(seq 1 3)
do
    $herd status test | grep "starting"
    sleep 0.3
done

grep "Waiting for test to start" "$log"

touch "$stamp"			# trigger starting->running transition
wait $herd_start_pid
wait $herd_stop_pid1
wait $herd_stop_pid2
$herd status test | grep stopped


$herd stop root

rm -rf "$confdir"
rm -rf "$datadir"
