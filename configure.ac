dnl Process this file with autoconf to produce a configure script.

AC_PREREQ(2.69)

dnl Initialization
AC_INIT([GNU Shepherd], [1.1.0rc1],
  [https://codeberg.org/shepherd/shepherd/issues],
  [shepherd], [https://shepherding.services])

AC_CONFIG_SRCDIR([modules/shepherd.scm])
AC_CONFIG_AUX_DIR([build-aux])

dnl We're fine with GNU make constructs, hence '-Wno-portability'.
AM_INIT_AUTOMAKE([1.11 gnu silent-rules -Wall -Wno-portability
  std-options color-tests])

dnl Enable silent rules by default.
AM_SILENT_RULES([yes])

AM_GNU_GETTEXT([external])
AM_GNU_GETTEXT_VERSION([0.19])

AC_CANONICAL_HOST
AC_PROG_MKDIR_P
AC_PROG_SED

dnl Compression programs.
AC_ARG_WITH([gzip],
  AS_HELP_STRING([--with-gzip=PROGRAM],
    [gzip program to use for log file compression]),
  [GZIP="$withval"])

if test -z "$GZIP"; then
  AC_PATH_PROG([GZIP], [gzip], [gzip])
else
  AC_MSG_CHECKING([for gzip])
  AC_MSG_RESULT([$GZIP])
fi
AC_SUBST([GZIP])

AC_ARG_WITH([zstd],
  AS_HELP_STRING([--with-zstd=PROGRAM],
    [zstd program to use for log file compression]),
  [ZSTD="$withval"])

if test -z "$ZSTD"; then
  AC_PATH_PROG([ZSTD], [zstd], [zstd])
else
  AC_MSG_CHECKING([for zstd])
  AC_MSG_RESULT([$ZSTD])
fi
AC_SUBST([ZSTD])

dnl The 'timeout' program, introduced in GNU Coreutils 7.0 (2008).
AC_PATH_PROG([TIMEOUT], [timeout], [not-found])
AM_CONDITIONAL([HAVE_TIMEOUT], [test "x$TIMEOUT" != "xnot-found"])
AC_SUBST([TIMEOUT])

dnl We require pkg.m4 (from pkg-config) and guile.m4 (from Guile.)
dnl Make sure they are available.
m4_pattern_forbid([PKG_CHECK_MODULES])
m4_pattern_forbid([GUILE_MODULE_AVAILABLE])
m4_pattern_forbid([GUILE_PKG$])

dnl Check for Guile.
GUILE_PKG([3.0])

dnl Checks for programs.
GUILE_PROGS

dnl (shepherd comm) uses (ice-9 soft-ports), which appeared in 3.0.10.
PKG_CHECK_MODULES([GUILE], [guile-3.0 >= 3.0.10])

guilemoduledir="${datarootdir}/guile/site/$GUILE_EFFECTIVE_VERSION"
guileobjectdir="${libdir}/guile/$GUILE_EFFECTIVE_VERSION/site-ccache"
AC_SUBST([guilemoduledir])
AC_SUBST([guileobjectdir])

dnl Check for extra dependencies.
GUILE_MODULE_AVAILABLE([have_fibers], [(fibers)])
if test "x$have_fibers" != "xyes"; then
  AC_MSG_ERROR([Fibers is missing; please install it.])
fi

GUILE_MODULE_AVAILABLE([have_recent_fibers], [(fibers ivars)])
if test "x$have_recent_fibers" != "xyes"; then
  AC_MSG_ERROR([Fibers appears to be too old; please install version 2.0 or later.])
fi

dnl Make sure Fibers does not create POSIX threads: since shepherd
dnl forks, it must be single-threaded.
AC_CACHE_CHECK([whether Fibers might create POSIX threads],
  [ac_cv_fibers_creates_pthreads],
  [GUILE_CHECK([retval],
    [(use-modules (fibers))
     (set! (@ (ice-9 threads) call-with-new-thread)
       (lambda _ (throw 'new-thread!)))
     (run-fibers (lambda () (spawn-fiber (lambda () 1)))
                 #:parallelism 1 #:hz 0)])
   if test "$retval" = 0; then
     ac_cv_fibers_creates_pthreads="no"
   else
     ac_cv_fibers_creates_pthreads="yes"
   fi])
if test "x$ac_cv_fibers_creates_pthreads" = "xyes"; then
  AC_MSG_ERROR([Fibers creates POSIX threads behind our back; aborting.])
fi

dnl Capture the location of Fibers' modules.
FIBERS_SOURCE_DIRECTORY="`\
  "$GUILE" -c '(display (dirname (search-path %load-path "fibers.scm")))'`"
FIBERS_OBJECT_DIRECTORY="`\
  "$GUILE" -c '(display (dirname (search-path %load-compiled-path "fibers.go")))'`"
AC_SUBST([FIBERS_SOURCE_DIRECTORY])
AC_SUBST([FIBERS_OBJECT_DIRECTORY])

dnl
dnl Low-level operating system interface.
dnl

AC_PROG_CC

AC_ARG_WITH([selinux-library],
  AS_HELP_STRING([--with-selinux-library=FILE],
    [use FILE as the default libselinux shared library]),
  [case "$withval" in
     yes) AC_MSG_ERROR([--with-selinux-library requires a file name]) ;;
     no) SELINUX_LIBRARY= ;;
     *) SELINUX_LIBRARY="$withval" ;;
   esac],
  [SELINUX_LIBRARY=auto])
AC_MSG_CHECKING([for libselinux shared library])
if test "x$SELINUX_LIBRARY" = xauto; then
  SELINUX_LIBRARY=`$CC -print-file-name=libselinux.so.1`
  if test "x$SELINUX_LIBRARY" = "xlibselinux.so.1" \
     || test ! -f "$SELINUX_LIBRARY"; then
    SELINUX_LIBRARY=
  fi
fi
case "$SELINUX_LIBRARY" in
  "") AC_MSG_RESULT([not found]) ;;
  /*)
    if test ! -f "$SELINUX_LIBRARY"; then
      AC_MSG_ERROR([libselinux shared library '$SELINUX_LIBRARY' not found])
    fi
    AC_MSG_RESULT([$SELINUX_LIBRARY])
    ;;
  *) AC_MSG_ERROR([libselinux shared library must be an absolute file name]) ;;
esac
AC_SUBST([SELINUX_LIBRARY])

dnl The 'shepherd' process calls Guile's 'pipe' procedure with an argument,
dnl which under the hood translates to 'pipe2'.  Guile's 'pipe' fails with
dnl ENOSYS when 'pipe2' is missing so check upfront whether it's supported.
dnl Systems without 'pipe2' are not supported.
AC_CHECK_FUNC([pipe2], [:],
  [AC_MSG_ERROR(['pipe2' is missing on this system])])

dnl In practice that value is fixed for all platforms in glibc, but better
dnl check it.
AC_MSG_CHECKING([the 'sysconf' constants])
AC_COMPUTE_INT([_SC_OPEN_MAX], [_SC_OPEN_MAX], [#include <unistd.h>])
AC_COMPUTE_INT([_SC_PAGESIZE], [_SC_PAGESIZE], [#include <unistd.h>])
AC_COMPUTE_INT([_SC_CLK_TCK], [_SC_CLK_TCK], [#include <unistd.h>])
AC_MSG_RESULT([done])
AC_SUBST([_SC_OPEN_MAX])
AC_SUBST([_SC_PAGESIZE])
AC_SUBST([_SC_CLK_TCK])

AC_MSG_CHECKING([<sys/reboot.h> constants])
AC_COMPUTE_INT([RB_AUTOBOOT], [RB_AUTOBOOT], [#include <sys/reboot.h>])
case "$host_os" in
  linux-gnu*)
    AC_COMPUTE_INT([RB_HALT_SYSTEM], [RB_HALT_SYSTEM], [#include <sys/reboot.h>])
    AC_COMPUTE_INT([RB_ENABLE_CAD], [RB_ENABLE_CAD], [#include <sys/reboot.h>])
    AC_COMPUTE_INT([RB_DISABLE_CAD], [RB_DISABLE_CAD], [#include <sys/reboot.h>])
    AC_COMPUTE_INT([RB_POWER_OFF], [RB_POWER_OFF], [#include <sys/reboot.h>])
    AC_COMPUTE_INT([RB_SW_SUSPEND], [RB_SW_SUSPEND], [#include <sys/reboot.h>])
    AC_COMPUTE_INT([RB_KEXEC], [RB_KEXEC], [#include <sys/reboot.h>])
    ;;
  gnu*)
    # On GNU/Hurd, the Mach-derived reboot.h uses different names, and
    # has a different set of features and flags.
    AC_COMPUTE_INT([RB_HALT_SYSTEM], [RB_HALT], [#include <sys/reboot.h>])
    AC_COMPUTE_INT([RB_POWER_OFF], [RB_HALT], [#include <sys/reboot.h>])
    RB_DISABLE_CAD="#f"
    RB_KEXEC="#f"
    ;;
  *)
    # What is this?  GNU/kFreeBSD?
    AC_MSG_WARN([not sure how to halt the system on '$host_os'])
    AC_COMPUTE_INT([RB_HALT_SYSTEM], [RB_HALT], [#include <sys/reboot.h>])
    AC_COMPUTE_INT([RB_POWER_OFF], [RB_POWEROFF], [#include <sys/reboot.h>])
    if test -z "$RB_POWER_OFF"; then
       AC_COMPUTE_INT([RB_POWER_OFF], [RB_HALT], [#include <sys/reboot.h>])
    fi
    RB_DISABLE_CAD="#f"
    RB_KEXEC="#f"
    ;;
esac

AC_SUBST([RB_DISABLE_CAD])
AC_SUBST([RB_AUTOBOOT])
AC_SUBST([RB_HALT_SYSTEM])
AC_SUBST([RB_POWER_OFF])
AC_SUBST([RB_KEXEC])
AC_MSG_RESULT([done])

SHEPHERD_COMPUTE_C_CONSTANTS([<sys/prctl.h>], [PR_SET_CHILD_SUBREAPER])

dnl Check the size of 'signalfd_siginfo'.  If it's undefined, returns zero.
AC_CHECK_SIZEOF([struct signalfd_siginfo], [], [#include <sys/signalfd.h>])
AC_CHECK_SIZEOF([sigset_t], [], [#include <signal.h>])

SHEPHERD_COMPUTE_C_CONSTANTS([<sys/signalfd.h>],
  [SFD_CLOEXEC, SFD_NONBLOCK])
SHEPHERD_COMPUTE_C_CONSTANTS([<sys/signal.h>],
  [SIG_BLOCK, SIG_UNBLOCK, SIG_SETMASK])

SIZEOF_STRUCT_SIGNALFD_SIGINFO="$ac_cv_sizeof_struct_signalfd_siginfo"
SIZEOF_SIGSET_T="$ac_cv_sizeof_sigset_t"
AC_SUBST([SIZEOF_STRUCT_SIGNALFD_SIGINFO])
AC_SUBST([SIZEOF_SIGSET_T])


SHEPHERD_COMPUTE_C_CONSTANTS([<time.h>],
  [CLOCK_REALTIME, CLOCK_MONOTONIC, CLOCK_BOOTTIME, CLOCK_REALTIME_ALARM, CLOCK_BOOTTIME_ALARM])

SHEPHERD_COMPUTE_C_CONSTANTS([<sys/timerfd.h>],
  [TFD_NONBLOCK, TFD_CLOEXEC, TFD_TIMER_ABSTIME, TFD_TIMER_CANCEL_ON_SET])

SHEPHERD_COMPUTE_C_CONSTANTS([<sys/inotify.h>],
  [IN_NONBLOCK, IN_CLOEXEC, IN_DELETE_SELF, IN_ATTRIB])

dnl The GNU libc declares 'close_range' and its constants in <unistd.h>, both
dnl for Linux and for the Hurd, provided '_GNU_SOURCE' is defined.
AC_MSG_CHECKING(['close_range' constants])
old_CPPFLAGS="$CPPFLAGS"
CPPFLAGS="-D_GNU_SOURCE $CPPFLAGS"
AC_COMPUTE_INT([CLOSE_RANGE_CLOEXEC], [CLOSE_RANGE_CLOEXEC],
  [#include <unistd.h>])
CPPFLAGS="$old_CPPFLAGS"

test -z "$CLOSE_RANGE_CLOEXEC" && CLOSE_RANGE_CLOEXEC=0

AC_SUBST([CLOSE_RANGE_CLOEXEC])
AC_MSG_RESULT([done])


AC_MSG_CHECKING([whether to build crash handler])
case "$host_os" in
  linux-gnu*)  build_crash_handler=yes;;
  *)           build_crash_handler=no;;
esac
AC_MSG_RESULT([$build_crash_handler])
AM_CONDITIONAL([BUILD_CRASH_HANDLER], [test "x$build_crash_handler" = "xyes"])

dnl Shell completions.

AC_ARG_WITH([bash-completion-dir],
  AS_HELP_STRING([--with-bash-completion-dir=DIR],
    [name of the Bash completion directory]),
  [bashcompletiondir="$withval"],
  [bashcompletiondir='${sysconfdir}/bash_completion.d'])
AC_SUBST([bashcompletiondir])

AC_ARG_WITH([fish-completion-dir],
  AS_HELP_STRING([--with-fish-completion-dir=DIR],
    [name of the Fish completion directory]),
  [fishcompletiondir="$withval"],
  [fishcompletiondir='${datadir}/fish/vendor_completions.d'])
AC_SUBST([fishcompletiondir])

dnl Manual pages.
AM_MISSING_PROG([HELP2MAN], [help2man])

dnl Finish.
AC_CONFIG_FILES([Makefile po/Makefile.in
                 modules/shepherd/system.scm])

AC_OUTPUT
