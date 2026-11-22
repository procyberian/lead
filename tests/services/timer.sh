# GNU Shepherd --- Test timed services.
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

XDG_STATE_HOME="$PWD/t-state-$$"
export XDG_STATE_HOME

socket="t-socket-$$"
conf="t-conf-$$"
log="t-log-$$"
pid="t-pid-$$"
service_pid="t-service-pid-$$"
service_child_pid="t-service-child-pid-$$"
service_log="t-service-log-$$"

herd="herd -s $socket"

trap "cat $log || true; rm -f $socket $conf $log $service_pid $service_child_pid $service_log;
      rm -r $XDG_STATE_HOME;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

mkdir -p "$XDG_STATE_HOME"

cat > "$conf" <<EOF
(use-modules (shepherd service timer) (srfi srfi-19))

(define endless
  "echo Started endless timer.; echo \$\$ > $PWD/$service_pid; sleep 500 & \
echo \$! > $PWD/$service_child_pid; wait")

(define rare-event
  (calendar-event
    #:hours '(12) #:minutes '(34)
    #:months
    (if (<= (date-month (current-date)) 6)
        '(12)
        '(1))))

(define timers
  (list (service '(timer-with-command)
		 #:start (make-timer-constructor
			  (calendar-event #:seconds (iota 60))
			  (command '("$SHELL" "-c" "echo \$GREETING from \$PWD."))
                          #:log-file "$service_log")
		 #:stop (make-timer-destructor))
        (service '(timer-with-procedure)
                 #:start (make-timer-constructor
			  (calendar-event #:seconds (iota 60))
                          (lambda () (display "Hello from procedure.\n")))
                 #:stop (make-timer-destructor))
        (service '(timer-that-throws)
                 #:start (make-timer-constructor
			  (calendar-event #:seconds (iota 60))
                          (lambda () (display "Throwing!\n") (mkdir "/")))
                 #:stop (make-timer-destructor)
	         #:actions (list timer-trigger-action))
        (service '(endless-timer)
                 #:start (make-timer-constructor
                          (calendar-event #:seconds (iota 60))
                          (command (quasiquote ("sh" "-c" ,endless)))
                          #:wait-for-termination? #t)
                 #:stop (make-timer-destructor))
        (service '(timer-that-takes-too-long)
                 #:start (make-timer-constructor
                          rare-event
                          (command (quote ("sh" "-c" "echo Sleeping.; exec sleep 100")))
                          #:max-duration 1)
                 #:stop (make-timer-destructor)
                 #:actions (list timer-trigger-action))
        (service '(timer-that-resists)   ;ignores SIGTERM
                 #:start (make-timer-constructor
                          rare-event
                          (command (quote ("sh" "-c"
                                           "trap 'echo \$\$ eats SIGTERM' TERM; while true; do sleep 1; done")))
                          #:max-duration 1)
                 #:stop (make-timer-destructor)
                 #:actions (list timer-trigger-action))
        (service '(timer-with-two-occurrences)
                 #:start (make-timer-constructor
                          (calendar-event #:seconds (iota 60))
                          (lambda () (display "limited number of occurrences\n"))
                          #:occurrences 2)
                 #:stop (make-timer-destructor))
        (service '(timer-without-matching-events)
                 #:start (make-timer-constructor
                          (calendar-event #:seconds '())  ;broken event!
                          (lambda () (display "What?!\n")))
                 #:stop (make-timer-destructor))
        (service '(persistent-timer)
                 #:start (make-timer-constructor
                          rare-event
                          (lambda () (display "I am persistent.\n"))
                          #:persistent? #t
                          #:catch-up? #t)
                 #:stop (make-timer-destructor)
                 #:actions (list timer-trigger-action))
        (service '(never-timer)
                 #:start (make-timer-constructor
                          rare-event
                          (command (quote ("sh" "-c" "echo Triggered from \$PWD."))
                                   #:directory "$PWD"))
                 #:stop (make-timer-destructor)
                 #:actions (list timer-trigger-action))))

(register-services timers)
EOF

# Set this variable for tests without timerfd support.
SHEPHERD_TIMER_PERIOD=1
export SHEPHERD_TIMER_PERIOD

rm -f "$pid"
TZ="UTC" \
GREETING="Hi" \
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &

# Wait till it's ready.
wait_for_file "$pid"

shepherd_pid="`cat $pid`"

$herd start timer-with-command
sleep 2
within_seconds 2 "grep 'Hi from ' '$service_log'"
$herd status timer-with-command | grep "Log file: $PWD/$service_log"
$herd status timer-with-command | grep "Hi from " # recent messages
$herd status timer-with-command | grep "exited successfully" # recent runs
$herd stop timer-with-command

$herd start timer-with-procedure
sleep 2
$herd status timer-with-procedure | grep "Completed in" # recent runs
grep "Hello from procedure" "$log"

$herd start timer-that-throws
$herd trigger timer-that-throws
eventually "grep 'Throwing' '$log'"
$herd status timer-that-throws | grep "Exception thrown.*mkdir" # recent runs

rm -f "$service_pid"
$herd start endless-timer
sleep 2
within_seconds 2 "grep 'Started endless timer' '$log'"
$herd status endless-timer | grep "Started endless timer" # recent messages
kill -0 $(cat "$service_pid")
until kill -0 $(cat "$service_child_pid"); do sleep 0.2; done
$herd status endless-timer | grep "Executing timer action"
$herd status endless-timer | grep "Child process: $(cat "$service_pid")"
$herd stop endless-timer
kill -0 $(cat "$service_pid") && false	     # Main process and its entire
kill -0 $(cat "$service_child_pid") && false # process group must be stopped.
grep "Process $(cat "$service_pid") of timer 'endless-timer' terminated" "$log"

$herd start timer-that-takes-too-long
for i in $(seq 3)
do
    $herd trigger timer-that-takes-too-long
    # Check "recent messages" and "recent runs" in the output of 'herd status'.
    until $herd status timer-that-takes-too-long | \
	    grep "[0-9][0-9]:[0-9][0-9] Sleeping"; do sleep 0.3; done
    until test $($herd status timer-that-takes-too-long | \
	    grep "terminated with signal 15" | wc -l) -eq $i; do sleep 0.3; done
    if $herd status timer-that-takes-too-long | grep "Child process"
    then false; else true; fi
    test $(grep "Terminating.*timer-that-takes-too-long.*after maximum duration" "$log" | wc -l) \
	 -eq $i
done

# Start several timer processes, all of which exceed #:max-duration and
# ignore SIGTERM.  They should eventually get SIGKILL just fine.
# See <https://codeberg.org/shepherd/shepherd/issues/2>.
$herd start timer-that-resists
for i in $(seq 1 10)
do
    $herd trigger timer-that-resists
done
until test $(grep "Terminating.*timer-that-resists.*after maximum duration" "$log" | wc -l) \
	  -eq $i; do sleep 0.3; done
until test $($herd status timer-that-resists -n 20 | \
		 grep "terminated with signal 9" | wc -l) -eq $i; do sleep 0.3; done
if $herd status timer-that-resists | grep "Child process"
then false; else true; fi

$herd start timer-with-two-occurrences

if grep "Not using timerfd" "$log"; then
    # Pause a bit before polling with 'herd status' so the timer gets a chance
    # to run.  This is necessary in the absence of timerfd support due to the
    # low-resolution clock defined by 'SHEPHERD_TIMER_PERIOD'.
    sleep 4
fi

eventually "$herd status timer-with-two-occurrences | grep stopped"
test $(grep "limited number of occurrences" "$log" | wc -l) -eq 2

$herd start timer-without-matching-events && false
$herd status timer-without-matching-events | grep "stopped.*failing"

$herd start never-timer
grep "Triggered from $PWD" "$log" && false
$herd trigger never-timer
eventually "grep 'Triggered from $PWD' '$log'"

# Display upcoming alarms in several timezones.  Note: the 'TZ' value "UTC-4"
# means 4h *West* of GMT, aka. "UTC+4" (info "(libc) Proleptic TZ").
TZ="UTC"   $herd status never-timer | grep 12:34 # same zone as 'shepherd'
TZ="UTC-4" $herd status never-timer | grep 16:34
TZ="UTC+2" $herd status never-timer | grep 10:34

$herd start persistent-timer
$herd trigger persistent-timer
eventually "grep 'I am persistent' '$log'"
$herd status persistent-timer | grep "Completed in" # recent runs

# Changing the 'default-environment-variables' setting must change the
# environment variables seen by the timer.
$herd set root default-environment-variables "GREETING=Saluton"
$herd start timer-with-command
eventually "grep 'Saluton from ' '$service_log'"

$herd stop root

wait "$(cat $pid)"

# Now amend the persistent state of the timer to pretend the last occurrence
# was a long time ago and check that shepherd catches up on missed events when
# started afresh.
cat "$XDG_STATE_HOME/shepherd/timers/persistent-timer"
sed -i "$XDG_STATE_HOME/shepherd/timers/persistent-timer" \
    -e 's/(past-runs ((success \([0-9]\+\) \([0-9]\+\)/(past-runs ((success 1234 1230/g'
cat "$XDG_STATE_HOME/shepherd/timers/persistent-timer"
rm "$pid"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &
wait_for_file "$pid"

$herd status persistent-timer | grep stopped
$herd start persistent-timer
eventually "grep 'persistent-timer.*catching up' '$log'"
eventually "$herd status persistent-timer | grep Awaiting"
test $($herd status persistent-timer | grep "Completed"| wc -l) -eq 2

$herd stop root
wait "$(cat $pid)"

# Check error reports when config is invalid.
cat > "$conf" <<EOF
(use-modules (shepherd service timer))

(calendar-event #:days-of-week '(1 2 3))  ;wrong!
EOF
rm -f "$pid"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &
eventually "grep 'invalid day of week' '$log'"

$herd stop root
