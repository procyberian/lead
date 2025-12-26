# GNU Shepherd --- Shell test library.
# Copyright © 2013-2014, 2016-2019, 2022-2025 Ludovic Courtès <ludo@gnu.org>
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

# eventually EXP
#
# Try EXP until it succeeds.
eventually ()
{
    until "$SHELL" -c "$@"; do sleep 0.3; done
}

# within_seconds SECONDS COMMAND
#
# Ensure COMMAND succeeds within SECONDS; fail otherwise.
within_seconds ()
{
    seconds=$1
    while [ $seconds -gt 0 ]
    do
	"$SHELL" -c "$2" && break
	sleep 1
	seconds="$(expr $seconds - 1)"
    done
    [ $seconds -gt 0 ] || "$SHELL" -c "$2"
}

# wait_for_file FILE
#
# Wait for FILE to show up.
wait_for_file ()
{
    eventually "test -f \"$1\""
}
