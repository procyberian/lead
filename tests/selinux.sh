# GNU Shepherd --- Test SELinux support.
# Copyright © 2026 coopi <coldsideofyourpillow@disroot.org>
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

socket_unavailable="t-selinux-socket-unavailable-$$"
conf_unavailable="t-selinux-conf-unavailable-$$"
log_unavailable="t-selinux-log-unavailable-$$"
pid_unavailable="t-selinux-pid-unavailable-$$"

socket_fixture="t-selinux-socket-fixture-$$"
conf_fixture="t-selinux-conf-fixture-$$"
log_fixture="t-selinux-log-fixture-$$"
pid_fixture="t-selinux-pid-fixture-$$"

c_file="t-selinux-fixture-$$.c"
library="$PWD/t-selinux-fixture-$$.so"
trace="$PWD/t-selinux-trace-$$"
plain_marker="$PWD/t-selinux-plain-$$"
labeled_marker="$PWD/t-selinux-labeled-$$"
context="system_u:system_r:shepherd_test_t:s0"
missing_library="$PWD/t-no-such-libselinux-$$.so"

stop_shepherd() {
	if test -s "$1"; then
		kill "$(cat "$1")" || true
	fi
	rm -f "$1"
}

cleanup() {
	stop_shepherd "$pid_unavailable"
	stop_shepherd "$pid_fixture"
	cat "$log_unavailable" "$log_fixture" 2>/dev/null || true
	rm -f "$socket_unavailable" "$conf_unavailable" "$log_unavailable" \
		"$socket_fixture" "$conf_fixture" "$log_fixture" \
		"$c_file" "$library" "$trace" "$plain_marker" "$labeled_marker"
}

configuration() {
	cat <<EOF
(register-services
 (list (service
        '(plain)
        #:start (make-process-constructor
                 '("$SHELL" "-c" "echo plain > $1; sleep 30"))
        #:stop (make-process-destructor))
       (service
        '(labeled)
        #:start (make-process-constructor
                 '("$SHELL" "-c" "echo labeled > $2; sleep 30")
                 #:selinux-context "$3")
        #:stop (make-process-destructor))))
EOF
}

write_config() {
	configuration "$2" "$3" "$4" >"$1"
}

fixture_source() {
	cat <<'EOF'
#define _POSIX_C_SOURCE 200809L

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int
is_selinux_enabled (void)
{
  return 1;
}

int
getcon_raw (char **context)
{
  *context = strdup ("kernel");
  return *context == NULL ? -1 : 0;
}

void
freecon (char *context)
{
  free (context);
}

int
selinux_init_load_policy (int *enforce)
{
  *enforce = 1;
  return 0;
}

int
setexeccon_raw (const char *context)
{
  const char *trace = getenv ("SHEPHERD_SELINUX_TEST_TRACE");
  FILE *port;

  if (trace == NULL)
    return 0;

  port = fopen (trace, "a");
  if (port == NULL)
    return -1;

  if (fprintf (port, "%s\n", context) < 0)
    {
      fclose (port);
      return -1;
    }

  return fclose (port);
}
EOF
}

compile_fixture() {
	# The fixture exercises Shepherd's libselinux ABI plumbing, not SELinux.
	fixture_source >"$1"
	"${CC:-gcc}" -Wall -Wextra -shared -fPIC "$1" -o "$2"
}

check_initialization() {
	"$GUILE" -c '
      (use-modules (shepherd system))
      (%selinux-library (car (reverse (command-line))))
      (let* ((module (resolve-interface (quote (shepherd selinux))))
             (initialize-selinux
              (module-ref module (quote initialize-selinux))))
        (unless (eq? (initialize-selinux) (quote loaded))
          (exit 1)))' "$1"
}

test_missing_library() {
	write_config "$conf_unavailable" "$plain_marker" "$labeled_marker" \
		"$context"

	# Selecting a missing library is harmless until SELinux is requested.
	shepherd -I -s "$socket_unavailable" -c "$conf_unavailable" \
		-l "$log_unavailable" --pid="$pid_unavailable" \
		--selinux-library="$missing_library" &
	wait_for_file "$pid_unavailable"

	herd -s "$socket_unavailable" start plain
	wait_for_file "$plain_marker"
	herd -s "$socket_unavailable" stop plain

	# An explicit context must not silently degrade without libselinux.
	if herd -s "$socket_unavailable" start labeled; then
		until herd -s "$socket_unavailable" status labeled | grep stopped; do
			sleep 0.1
		done
	fi
	test ! -e "$labeled_marker"
	grep 'SELinux context requested but libselinux is unavailable' \
		"$log_unavailable"

	stop_shepherd "$pid_unavailable"
}

test_fixture_library() {
	check_initialization "$library"
	write_config "$conf_fixture" "$plain_marker" "$labeled_marker" "$context"
	rm -f "$trace" "$labeled_marker"

	# Exercise the real fork/exec path through the selected library.
	SHEPHERD_SELINUX_TEST_TRACE="$trace" \
		shepherd -I -s "$socket_fixture" -c "$conf_fixture" \
		-l "$log_fixture" --pid="$pid_fixture" \
		--selinux-library="$library" &
	wait_for_file "$pid_fixture"

	herd -s "$socket_fixture" start labeled
	wait_for_file "$trace"
	wait_for_file "$labeled_marker"
	grep -Fx "$context" "$trace"
	herd -s "$socket_fixture" stop labeled

	stop_shepherd "$pid_fixture"
}

trap cleanup EXIT

test_missing_library
compile_fixture "$c_file" "$library"
test_fixture_library
