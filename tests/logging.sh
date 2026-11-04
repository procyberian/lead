# GNU Shepherd --- Test the logging capabilities of 'make-process-constructor'.
# Copyright © 2022-2026 Ludovic Courtès <ludo@gnu.org>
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
service_script="t-service-script-$$"
service_pid="t-service-pid-$$"
service_log="t-service-log-$$"
service2_log="t-service2-log-$$"

herd="herd -s $socket"

trap "cat $log || true; rm -f $socket $conf $service_pid $service_log $service2_log $service_script $log;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

cat > "$service_script" <<EOF
echo STARTING
echo \$\$ > "$PWD/$service_pid"
echo STARTED >&2
echo café anyone?
printf "latin1 garbage: \347a alors !\n"
exec sleep 600
EOF

cat > "$conf"<<EOF
(use-modules (ice-9 match))

(define %command
  '("$SHELL" "$PWD/$service_script"))

(define %talkative-command
  ;; This command is used for 'herd follow' tests.  Make sure it produces
  ;; sufficient amounts of output so that 'herd follow' gets EPIPE quickly
  ;; when used in a pipeline.
  '("$SHELL" "-c" "while true; do echo heartbeat \$RANDOM; head -10 < $PWD/Makefile; sleep 0.5; done"))

(register-services
 (list (service
	 ;; Service with built-in logging.
	 '(test-builtin-logging)
	 #:start (make-process-constructor %command
					    #:pid-file "$PWD/$service_pid")
	 #:stop  (make-process-destructor)
	 #:respawn? #f)

       (service
         ;; Service with built-in logging, not emitting a newline in its log.
         '(test-logging-without-newline)
         #:start (make-process-constructor
                  '("$SHELL" "-c" "echo \$first; echo -n \$second")
                  #:environment-variables
                  '("first=aaaaa" "second=bbbbb"))
         #:stop (make-process-destructor)
         #:respawn? #f)

       (service
         '(test-logging-upon-stop)
         #:start (make-process-constructor
                  '("$SHELL" "-c" "trap 'while true; do echo refusing to leave; sleep 0.3; done' TERM; sleep 300"))
         #:stop (make-process-destructor #:grace-period 3) ;don't wait too long
         #:respawn? #f)

       (service
	 ;; Service with built-in logging.
	 '(test-file-logging)
	 #:start (make-process-constructor %command
					    #:log-file "$PWD/$service_log"
					    #:pid-file "$PWD/$service_pid")
	 #:stop  (make-process-destructor)
	 #:respawn? #f)

       (service
	 ;; Service with built-in logging.
	 '(talkative-builtin-logging)
	 #:start (make-process-constructor %talkative-command)
	 #:stop  (make-process-destructor)
	 #:respawn? #f)

       (service
	 ;; Service with file logging.
	 '(talkative-file-logging)
	 #:start (make-process-constructor %talkative-command
                                           #:log-file "$PWD/$service2_log")
	 #:stop  (make-process-destructor)
	 #:respawn? #f)))

;; Start it upfront to make sure the logging fiber works.
(start-service (lookup-service 'test-file-logging))
EOF

rm -f "$pid"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &

# Wait till it's ready.
wait_for_file "$pid"

shepherd_pid="`cat $pid`"

wait_for_file "$service_pid"
eventually "$herd status test-file-logging | grep running"

# Wait until all the messages have been logged.
eventually "grep \"latin1 garbage\" \"$service_log\""

cat "$service_log"
for message in "STARTING" "STARTED" "café" "latin1 garbage: .* alors"
do
    grep -E '^2[0-9]{3}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} '"$message" "$service_log"
done

$herd status test-file-logging | grep "Log file: $PWD/$service_log"

$herd status test-file-logging | \
    grep -E '^  2[0-9]{3}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} STARTING'
$herd status test-file-logging | \
    grep -E '^  2[0-9]{3}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} STARTED'


# Return the file descriptor corresponding to the given file.
find_file_descriptor ()
{
    for fd in "/proc/$shepherd_pid/fd"/*
    do
	if [ "$(readlink $fd)" = "$1" ]
	then
	    echo "$fd"
	    break
	fi
    done
}

if test -d "/proc/$$/fd"
then
    # At this point, the log file is open.
    test -n "$(find_file_descriptor "$PWD/$service_log")"

    # Stop the service and ensure the log file has been closed.
    $herd stop test-file-logging
    test -z "$(find_file_descriptor "$PWD/$service_log")"
else
    # On GNU/Hurd, /proc, when mounted, does not expose as much information as
    # that of Linux; it lacks the 'fd' sub-directory.
    echo "cannot inspect open file descriptors; skipping" >&2
fi

rm -f "$service_pid"
$herd start test-builtin-logging

# Wait until all the messages have been logged.
eventually "grep \"latin1 garbage\" \"$log\""

for message in "STARTING" "STARTED" "café" "latin1 garbage: .* alors"
do
    # Those might be logged as "[sh] MESSAGE" or "sh[123] MESSAGE" depending
    # on when the 'set-process-id' message is received by the logger.
    grep -E '^2[0-9]{3}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} .*'"$(basename $SHELL)"'.* '"$message" "$log"
done

$herd status test-builtin-logging | grep -v "Log file"
$herd status test-builtin-logging | \
    grep -E '^  2[0-9]{3}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} STARTING'
$herd status test-builtin-logging | \
    grep -E '^  2[0-9]{3}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} STARTED'

# Check what happens when logging without a newline.
$herd start test-logging-without-newline
eventually "$herd status test-logging-without-newline | grep stopped"

$herd status root -n 10 | grep aaaaa
$herd status root -n 10 | grep bbbbb
grep aaaaa "$log"
grep bbbbb "$log"

# Check what happens with services that start logging once they're stopping.
# This used to deadlock: <https://issues.guix.gnu.org/77373>.
$herd start test-logging-upon-stop
$herd status test-logging-upon-stop | grep running
pid="`$herd status test-logging-upon-stop | grep PID \
   | sed -es'/.*PID: \([0-9]\+\)$/\1/g'`"
kill -0 $pid
$herd stop test-logging-upon-stop
$herd status test-logging-upon-stop | grep stopped
grep "$(basename $SHELL)\[$pid\] refusing to leave" "$log"
$herd status

# Following services.

$herd start talkative-builtin-logging

# Stop the pipe on the first occurrence of the word "heartbeat", causing
# shepherd to get EPIPE when it eventually tries to send more data.
$herd follow talkative-builtin-logging | head -20 | grep heartbeat

$herd status talkative-builtin-logging
$herd stop talkative-builtin-logging

$herd start talkative-file-logging
$herd follow talkative-file-logging | head -20 | grep heartbeat
if $herd follow talkative-file-logging > /dev/full; then false; else true; fi

# Start two followers, stop the service they follow, and check that the
# followers terminated with exit code 0.
before="$(grep "Following service talkative-file-logging" "$log" | wc -l)"
$herd follow talkative-file-logging > /dev/null &
herd_pid1=$!
$herd follow talkative-file-logging > /dev/null &
herd_pid2=$!

# Wait until the two followers are actually following.
until [ $(grep "Following service talkative-file-logging" "$log" | wc -l) -eq $(expr "$before" + 2) ]
do sleep 0.3; done

$herd stop talkative-file-logging
wait $herd_pid1
wait $herd_pid2

# Invoking 'follow' on a service that is stopped must trigger an error.
if $herd follow talkative-file-logging; then false; else true; fi

grep "End of file while following talkative-file-logging." "$log"

$herd eval root "(let loop () (format #t \"hi from ~a~%\" (getpid)) (sleep 0.2) (loop))" &
herd_eval_pid=$!
$herd follow root | head -10 | grep "hi from $shepherd_pid"
kill $herd_eval_pid

$herd stop root
