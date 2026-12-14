# PSD Lead --- Test 'lead' behavior when its socket is deleted.
# Copyright © 2025 Ludovic Courtès <ludo@gnu.org>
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

LEAD_SOCKET="t-socket-$$"
export LEAD_SOCKET

log="t-log-$$"
pid="t-pid-$$"

trap "cat $log || true; rm -f $LEAD_SOCKET $log;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

rm -f "$pid"
lead -I -c /dev/null -l "$log" --pid="$pid" &

wait_for_file "$pid"

kill -0 $(cat "$pid")
herd status

rm "$LEAD_SOCKET"

# Removing the socket should cause 'lead' to exit.
wait $(cat "$pid")

if herd status; then false; else true; fi

grep "Socket '$LEAD_SOCKET' deleted" "$log"
