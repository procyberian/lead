dnl shepherd.m4 -- Supporting Autoconf macros.
dnl Copyright (C) 2026 Ludovic Courtès <ludo@gnu.org>
dnl
dnl This file is part of the GNU Shepherd.
dnl
dnl The GNU Shepherd is free software; you can redistribute it and/or modify it
dnl under the terms of the GNU General Public License as published by
dnl the Free Software Foundation; either version 3 of the License, or (at
dnl your option) any later version.
dnl
dnl The GNU Shepherd is distributed in the hope that it will be useful, but
dnl WITHOUT ANY WARRANTY; without even the implied warranty of
dnl MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
dnl GNU General Public License for more details.
dnl
dnl You should have received a copy of the GNU General Public License
dnl along with the GNU Shepherd.  If not, see <https://www.gnu.org/licenses/>.

dnl SHEPHERD_COMPUTE_C_CONSTANTS HEADER CONSTANTS
dnl
dnl Compute the value of the given CONSTANTS.  If one of them is not found,
dnl set its value to zero.  Substitute each one of CONSTANT.
AC_DEFUN([SHEPHERD_COMPUTE_C_CONSTANTS], [
  AC_MSG_CHECKING([$1 constants])

  m4_foreach([CONSTANT], [$2], [
    AC_COMPUTE_INT(CONSTANT, CONSTANT, [#include $1])

    dnl If the above returns the empty string, then the constant is undefined.
    dnl Set it to zero.
    test -z "$CONSTANT" && CONSTANT=0
    AC_SUBST(CONSTANT)
  ])

  AC_MSG_RESULT([done])
])
