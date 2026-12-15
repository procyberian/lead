# PSD Lead --- Test security hardening defaults.
# Copyright © 2026 the PSD Lead authors
#
# This file is part of the PSD Lead.
#
# The PSD Lead is free software; you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by the
# Free Software Foundation; either version 3 of the License, or (at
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

conf="t-security-conf-$$"
log="t-security-log-$$"
out="t-security-out-$$"
pid="t-security-pid-$$"
secure_dir="t-security-secure-$$"
insecure_dir="t-security-insecure-$$"

trap "cat $log || true; rm -rf $secure_dir $insecure_dir;
      rm -f $conf $log $out;
      test -f $pid && kill \`cat $pid\` || true; rm -f $pid" EXIT

# A configuration file owned by the user and not writable by group or others
# is accepted.
cat >"$conf" <<EOF
(register-services (list))
EOF
chmod 600 "$conf"
lead -c "$conf" -n

# A group- or world-writable configuration file is rejected before it is
# evaluated.
chmod 666 "$conf"
if lead -c "$conf" -n >"$out" 2>&1; then
    false
fi
grep "writable by group or others" "$out"

# The control socket directory must be private unless --insecure is used.
mkdir -m 755 "$insecure_dir"
if lead -s "$insecure_dir/socket" -c /dev/null -l "$log" --pid="$pid" \
        >"$out" 2>&1; then
    false
fi
grep "socket directory has insecure permissions" "$out"

# The control socket itself is only accessible to its owner.
mkdir -m 700 "$secure_dir"
lead -s "$secure_dir/socket" -c /dev/null -l "$log" --pid="$pid" &
wait_for_file "$pid"
test "$(stat -c %a "$secure_dir/socket")" = "600"

herd -s "$secure_dir/socket" status root | grep running
herd -s "$secure_dir/socket" stop root
