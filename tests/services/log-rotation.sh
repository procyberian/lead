# GNU Shepherd --- Test log rotation.
# Copyright © 2024-2026 Ludovic Courtès <ludo@gnu.org>
# Copyright © 2026 Maxim Cournoyer <maxim@guixotic.coop>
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
service_log1="$PWD/t-service-log1-$$"
service_log2="$PWD/t-service-log2-$$"
service_log3="$PWD/t-service-log3-$$"
external_log="$PWD/t-service-extlog-$$"
invalid_external_log="$PWD/t-service-invalid-extlog-$$"
external_log_directory="$PWD/t-service-extlog-dir-$$"

herd="herd -s $socket"

trap "zcat $log.* || true; cat $log || true;
      rm -f $socket $conf $log* $service_log1* $service_log2* $service_log3* $external_log*;
      rmdir $invalid_external_log;
      rm -rf $external_log_directory;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

cat > "$conf" <<EOF
(use-modules (shepherd service log-rotation)
             (shepherd service timer)
             (srfi srfi-19))

(define logging-command
  '("$SHELL" "-c" "while true; do echo logging things; sleep 0.2; done"))

(define today
  (time-utc->date (current-time time-utc)))

(define past-month
  (if (= 1 (date-month today))
      12
      (- (date-month today) 1)))

(%default-rotation-size-threshold 0)

(define services
  (list (service '(one)
		 #:start (make-process-constructor
                          logging-command
                          #:log-file "$service_log1")
		 #:stop (make-process-destructor))
        (service '(two)
		 #:start (make-process-constructor
                          '("sleep" "600")
                          #:log-file "$service_log2")
		 #:stop (make-process-destructor))
        (service '(three)
                 #:start (make-timer-constructor
                          (calendar-event
                            #:months
                            (if (<= (date-month (current-date)) 6)
                                '(12)
                                '(1)))
                          (command '("sh" "-c" "echo Timer triggered from \$PWD.")
	                           #:directory "$PWD")
                          #:persistent? #f
                          #:log-file "$service_log3")
                 #:stop (make-timer-destructor)
                 #:actions (list timer-trigger-action))
        (log-rotation-service
          ;; Arrange so that it does not trigger automatically.
          (calendar-event #:months (list past-month))
          #:external-log-files '("$invalid_external_log" "$external_log")
          #:rotation-size-threshold 0)))

(register-services services)
EOF

rm -f "$pid"
shepherd -I -s "$socket" -c "$conf" -l "$log" --pid="$pid" &

# Wait till it's ready.
wait_for_file "$pid"

shepherd_pid="$(cat "$pid")"

file_descriptors ()
{
    ls -l /proc/$shepherd_pid/fd/[0-9]* | sort
}

file_descriptor_count ()
{
    file_descriptors | wc -l
}

$herd start one
$herd start two
$herd start log-rotation

sleep 0.5

for file in "$service_log1" "$service_log2" "$external_log" "$invalid_external_log" "$log"
do
    $herd files log-rotation | grep "$file"
done

# The output of the 'files' action should not be captured in the main log.
first_line="$($herd files log-rotation | head -1)"
grep "$first_line" "$log" && false

test -f "$service_log1"
test -f "$service_log2"
echo "This is an external log file." > "$external_log"

mkdir "$invalid_external_log"			# not a regular file, so should not be rotated

# First rotation.
$herd trigger log-rotation

eventually "grep 'Rotated ' '$log'"

test -f "$service_log1"
test -f "$service_log2"
test -f "$log"
wait_for_file "$service_log1.1.gz"
wait_for_file "$log.1.gz"
test -f "$service_log2.1.gz" && false

wait_for_file "$external_log.1.gz"
gunzip < "$external_log.1.gz" | grep "external log file"
test -f "$external_log"
"$GUILE" -c "(exit (zero? (stat:size (stat \"$external_log\"))))"

zgrep "Not rotating .*$invalid_external_log" "$log"* # not a regular file

# Second rotation.
$herd trigger log-rotation

wait_for_file "$service_log1.2.gz"
wait_for_file "$service_log1.1.gz"
wait_for_file "$log.2.gz"
test -f "$service_log1"
test -f "$service_log2.1.gz" && false

# Third rotation, with deletion of old log file.  Wait until "$service_log1"
# is non-empty since we want it to be rotated.
touch -d "2017-10-01" "$service_log1.2.gz"
eventually "test -s '$service_log1'"
$herd trigger log-rotation

# The "Deleting ..." message might end up in the current $log or in $log.1.gz,
# depending on the order in which they are rotated.
until zgrep "Deleting .*$service_log1.2.gz" "$log"*; do sleep 0.2; tail -10 "$log"; done
wait_for_file "$service_log1.2.gz"
wait_for_file "$service_log1.1.gz"
test -f "$service_log1.3.gz" && false

# Rotating the log file of a timer, after the timer has run.  At that
# point the file logger is still up but its output port is closed (because
# the process the timer spawned has terminated).  Log rotation should still
# be able to proceed.
initial_fds=$(file_descriptors)
initial_fd_count=$(file_descriptor_count)
check_for_new_fds ()
{
    is_error=$1
    log_level=$(test -n "$is_error" && echo error || echo info)
    set +x
    if [ "$(file_descriptor_count)" -gt "$initial_fd_count" ]; then
        echo "$log_level: new file descriptors created:"
        comm -13 \
             <(printf '%s\n' "$initial_fds" | sort) \
             <(printf '%s\n' "$(file_descriptors)" | sort)
        if [ -n "$is_error" ]; then
            false
        fi
    fi
    set -x
}

$herd start three
$herd trigger three
wait_for_file "$service_log3"
while $herd status three | grep "Child process"; do sleep 0.2; done
$herd status three | grep "Timer triggered from $PWD"
check_for_new_fds

# Check that the timer's log is subject to rotation and trigger rotation.
$herd files log-rotation | grep "$service_log3"
$herd trigger log-rotation
wait_for_file "$service_log3.1.gz"
$herd status three
$herd status three | grep "Timer triggered from $PWD"
check_for_new_fds

# Do it once more.
$herd trigger three
$herd trigger log-rotation
wait_for_file "$service_log3.2.gz"
$herd status three
$herd stop three
check_for_new_fds is_error

# Check use of a latent expression for #:external-log-files.

cat > "$conf" <<EOF
(use-modules (shepherd service log-rotation)
             (shepherd service timer)
             (srfi srfi-19))

(define today
  (time-utc->date (current-time time-utc)))

(define past-month
  (if (= 1 (date-month today))
      12
      (- (date-month today) 1)))

(register-services
  (list (log-rotation-service
          ;; Arrange so that it does not trigger automatically.
          (calendar-event #:months (list past-month))
          #:external-log-files
          (latent (append (list-of-files "$external_log_directory" "log$")
                          '("$external_log")))
          #:rotation-size-threshold 0)))
EOF

$herd load root "$conf"
$herd restart log-rotation
test $($herd files log-rotation | grep external | wc -l) -eq 1
mkdir "$external_log_directory"
for base in AAA BBB CCC DDD; do
    touch "$external_log_directory/$base.log"
done
for base in AAA BBB CCC DDD; do
    $herd files log-rotation | grep external | \
	grep "$external_log_directory/$base"
done

$herd stop log-rotation
