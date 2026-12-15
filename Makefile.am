# Makefile.am -- How to build and install the Lead.
# Copyright © 2002, 2003 Wolfgang Jährling <wolfgang@pro-linux.de>
# Copyright © 2013-2016, 2018-2020, 2022-2026 Ludovic Courtès <ludo@gnu.org>
# Copyright © 2018 Carlo Zancanaro <carlo@zancanaro.id.au>
# Copyright © 2023 Oleg Pykhalov <go.wigust@gmail.com>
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

# The main programs.
bin_SCRIPTS = lead herd
sbin_SCRIPTS = halt reboot
templates =					\
  lead.in herd.in halt.in reboot.in		\
  modules/lead/config.scm.in		\
  modules/lead/system.scm.in

# Build this module first.
BUILT_SOURCES = modules/lead/config.scm

# The source files.
# XXX: we can't use 'nobase_' because of the modules/ subdirectory.
dist_guilemodule_DATA =				\
  modules/lead.scm
nodist_guileobject_DATA = $(dist_guilemodule_DATA:%.scm=%.go)

leadsubdir = $(guilemoduledir)/lead
servicesubdir = $(guilemoduledir)/lead/service
dist_leadsub_DATA =				\
  modules/lead/args.scm			\
  modules/lead/colors.scm			\
  modules/lead/endpoints.scm		\
  modules/lead/logger.scm			\
  modules/lead/process.scm			\
  modules/lead/real-time.scm		\
  modules/lead/selinux.scm			\
  modules/lead/service.scm			\
  modules/lead/settings.scm			\
  modules/lead/support.scm			\
  modules/lead/comm.scm
nodist_leadsub_DATA =			\
  modules/lead/config.scm			\
  modules/lead/system.scm
dist_servicesub_DATA =				\
  modules/lead/service/log-rotation.scm	\
  modules/lead/service/monitoring.scm	\
  modules/lead/service/repl.scm		\
  modules/lead/service/system-log.scm	\
  modules/lead/service/timer.scm		\
  modules/lead/service/transient.scm

leadgosubdir = $(guileobjectdir)/lead
servicegosubdir = $(guileobjectdir)/lead/service
nodist_leadgosub_DATA =			\
  modules/lead/config.go			\
  modules/lead/system.go			\
  $(dist_leadsub_DATA:%.scm=%.go)
nodist_servicegosub_DATA =			\
  $(dist_servicesub_DATA:%.scm=%.go)

scriptsdir = $(leadsubdir)/scripts
dist_scripts_DATA =				\
  modules/lead/scripts/halt.scm		\
  modules/lead/scripts/herd.scm		\
  modules/lead/scripts/reboot.scm

scriptsgodir = $(leadgosubdir)/scripts
nodist_scriptsgo_DATA =				\
  $(dist_scripts_DATA:%.scm=%.go)

CLEANFILES =						\
  $(nodist_guilemodule_DATA) $(nodist_leadsub_DATA)	\
  $(nodist_guileobject_DATA)				\
  $(nodist_leadgosub_DATA)				\
  $(nodist_servicegosub_DATA)				\
  $(nodist_scriptsgo_DATA)				\
  $(bin_SCRIPTS) $(sbin_SCRIPTS)


# Crash handler.

EXTRA_DIST =					\
  etc/crash-handler.c				\
  build-aux/announcement-text.scm		\
  build-aux/announcement-template.txt		\
  build-aux/make-sbom.sh			\
  build-aux/release-artifacts.sh		\
  build-aux/test-driver.scm			\
  build-aux/xgettext.scm			\
  SECURITY.md					\
  .pre-commit-config.yaml			\
  .gitleaks.toml				\
  .forgejo/workflows/ci.yml			\
  .guix/channels.scm				\
  guix.scm					\
  .guix/modules/lead-package.scm		\
  .guix/manifest.scm				\
  LICENSE_POLICY.md				\
  LICENSE-AGPL-3.0.txt				\
  NOTICE					\
  docs/PSD-ARCHITECTURE.md			\
  docs/PSD-ROADMAP.md				\
  docs/RELEASE.md

if BUILD_CRASH_HANDLER

# Build the crash handler "manually" rather than with Libtool.

all-local: etc/crash-handler.so
install-crash-handler:
	$(MKDIR_P) $(DESTDIR)$(pkglibdir)
	$(INSTALL) -m 755 etc/crash-handler.so \
	           $(DESTDIR)$(pkglibdir)/crash-handler.so

etc/crash-handler.so: etc/crash-handler.c
	$(AM_V_GEN)$(MKDIR_P) etc;			\
	$(CC) $(CPPFLAGS) $(CFLAGS) $(LDFLAGS)		\
	  -Wall -fstack-protector-strong -D_FORTIFY_SOURCE=2	\
	  -Wl,-z,relro -Wl,-z,now -shared -fPIC -o "$@" "$^"

CLEANFILES += etc/crash-handler.so

else !BUILD_CRASH_HANDLER

install-crash-handler:

endif !BUILD_CRASH_HANDLER

.PHONY: install-crash-handler


# Documentation.
info_TEXINFOS = doc/lead.texi
doc_lead_TEXINFOS = doc/fdl-1.3.texi

AM_V_HELP2MAN = $(AM_V_HELP2MAN_$(V))
AM_V_HELP2MAN_ = $(AM_V_HELP2MAN_$(AM_DEFAULT_VERBOSITY))
AM_V_HELP2MAN_0 = @echo "  HELP2MAN" $@;

HELP2MANFLAGS = --source=PSD --info-page=$(PACKAGE_TARNAME)
gen_man = $(AM_V_HELP2MAN)LANGUAGE= $(HELP2MAN) $(HELP2MANFLAGS)

doc/lead.1: modules/lead.scm configure.ac
	$(gen_man) --name="Service manager for the PSD system" \
	--output="$@" "$(top_builddir)/`basename "$@" .1`"

doc/herd.1: modules/lead/scripts/herd.scm configure.ac
	$(gen_man) --name="Control the PSD Lead service manager" \
	--output="$@" "$(top_builddir)/`basename "$@" .1`"

doc/%.8: modules/lead/scripts/%.scm configure.ac
	$(gen_man) --section=8 --output="$@"	\
	--include=$(srcdir)/$@.h2m			\
	  "$(top_builddir)/`basename "$@" .8`"

EXTRA_DIST += doc/halt.8.h2m doc/reboot.8.h2m

dist_man1_MANS = doc/lead.1 doc/herd.1
dist_man8_MANS = doc/halt.8 doc/reboot.8

# Shell completion files.
dist_bashcompletion_DATA = etc/completion/bash/herd
dist_fishcompletion_DATA = etc/completion/fish/herd.fish

# Things not automatically included in the distribution.
EXTRA_DIST +=					\
  build-aux/config.rpath			\
  ChangeLog-2003				\
  $(templates)					\
  doc/examples/README				\
  doc/examples/awesomeadam.scm			\
  doc/examples/wolfgangj.scm

# Create the socket directory (aka. 'default-socket-dir'.)  Make it
# accessible only by its owner since otherwise 'lead' suggests using
# '--insecure'.  This is just a convenience, so allow it to fail.
install-data-local:
	-$(MKDIR_P) $(DESTDIR)$(localstatedir)/run/lead
	-chmod 700 $(DESTDIR)$(localstatedir)/run/lead

# Relocate the script---i.e., have them refer to the installed module
# directory.
install-exec-hook: install-executable-symlinks install-crash-handler
	for script in							\
	   $(bin_SCRIPTS:%=$(DESTDIR)$(bindir)/%)			\
	   $(sbin_SCRIPTS:%=$(DESTDIR)$(sbindir)/%) ;			\
	do								\
	  $(SED) -e's|$(abs_top_srcdir)/modules\(.*\)%load-path|$(guilemoduledir)\1%load-path|g' \
	         -e's|$(abs_top_builddir)/modules\(.*\)%load-compiled-path|$(guileobjectdir)\1%load-compiled-path|g' \
	         -i $$script ;						\
	done

# Download PO files (translations).
download-po-files:
	for lang in `grep -v '^[[:blank:]]*#' < "$(top_srcdir)/po/LINGUAS"`; do	\
	  if wget -nv -O "$(top_srcdir)/po/$$lang.po.tmp"			\
	    "https://translationproject.org/latest/lead/$$lang.po" ;	\
	  then									\
	    mv "$(top_srcdir)/po/$$lang.po"{.tmp,} ;				\
	  else									\
	    rm "$(top_srcdir)/po/$$lang.po.tmp"	;				\
	  fi ;									\
	done

.PHONY: download-po-files

# Install 'shutdown' as a symlink to 'halt; XXX: someday we'll do
# better.
install-executable-symlinks:
	cd $(DESTDIR)$(sbindir); ln -sf halt shutdown

# Remove the 'shutdown' symlink and 'crash-handler.so'.
uninstall-hook:
	cd $(DESTDIR)$(sbindir); rm -f shutdown
	cd $(DESTDIR)$(pkglibdir); rm -f crash-handler.so

# 'sed' expression to instantiate templates.
instantiate =						\
  -e 's,%PREFIX%,${prefix},g'				\
  -e 's,%modsrcdir%,${abs_top_srcdir}/modules,g'	\
  -e 's,%modbuilddir%,${abs_top_builddir}/modules,g'	\
  -e 's,%localstatedir%,${localstatedir},g'		\
  -e 's,%runstatedir%,${runstatedir},g'			\
  -e 's,%pkglibdir%,${pkglibdir},g'			\
  -e 's,%sysconfdir%,${sysconfdir},g'			\
  -e 's,%localedir%,${localedir},g'			\
  -e 's,%VERSION%,@VERSION@,g'				\
  -e 's,%PACKAGE_BUGREPORT%,@PACKAGE_BUGREPORT@,g'	\
  -e 's,%PACKAGE_NAME%,@PACKAGE_NAME@,g'		\
  -e 's,%PACKAGE_URL%,@PACKAGE_URL@,g'			\
  -e 's,%FIBERS_SOURCE_DIRECTORY%,@FIBERS_SOURCE_DIRECTORY@,g' \
  -e 's,%FIBERS_OBJECT_DIRECTORY%,@FIBERS_OBJECT_DIRECTORY@,g' \
  -e 's,%GUILE%,$(GUILE),g'

# Instantiate templates.

# Emit a 'chmod +x' command only if $@ matches one of the scripts.
maybe_executable =					\
   $(subst $@,chmod +x $@,				\
      $(findstring $@,$(bin_SCRIPTS) $(sbin_SCRIPTS)))

%: %.in Makefile
	$(AM_V_GEN)$(MKDIR_P) "`dirname $@`" ;		\
	$(SED) $(instantiate) < $< >$@ ;		\
	$(maybe_executable)

modules/lead/config.scm: modules/lead/config.scm.in Makefile
	$(MKDIR_P) "`dirname $@`"
	$(SED) $(instantiate) < $< >$@

GUILE_WARNINGS =					\
  -Wformat -Wunbound-variable -Warity-mismatch		\
  -Wmacro-use-before-definition -Wuse-before-definition

AM_V_GUILEC = $(AM_V_GUILEC_$(V))
AM_V_GUILEC_ = $(AM_V_GUILEC_$(AM_DEFAULT_VERBOSITY))
AM_V_GUILEC_0 = @echo "  GUILEC  " $@;

# Make sure 'modules/lead/{config,system.scm}' are built first.
# Unset 'GUILE_LOAD_COMPILED_PATH' so we can be sure that any .go file that we
# load comes from the build directory.
# XXX: Use the C locale for when Guile lacks
# <http://git.sv.gnu.org/cgit/guile.git/commit/?h=stable-2.0&id=e2c6bf3866d1186c60bacfbd4fe5037087ee5e3f>.
%.go: %.scm $(templates:%.in=%)
	$(AM_V_GUILEC)$(MKDIR_P) "`dirname "$@"`" ;	\
	$(AM_V_P) && out=1 || out=- ;			\
	unset GUILE_LOAD_COMPILED_PATH ; 		\
	LC_ALL=C GUILE_AUTO_COMPILE=0			\
	$(GUILD) compile --target="$(host)"		\
	  -L "$(top_builddir)/modules"			\
	  -L "$(top_srcdir)/modules"			\
	  $(GUILE_WARNINGS)				\
	  -o "$@" "$<" >&$$out

SUFFIXES = .go

TESTS =						\
  tests/basic.sh				\
  tests/config-failure.sh			\
  tests/dependent-service-stop.sh		\
  tests/starting-status.sh			\
  tests/stopping-status.sh			\
  tests/startup-failure.sh			\
  tests/socket-deletion.sh			\
  tests/replacement.sh				\
  tests/respawn.sh				\
  tests/respawn-inhibition.sh			\
  tests/respawn-throttling.sh			\
  tests/restart.sh				\
  tests/misbehaved-client.sh			\
  tests/no-home.sh				\
  tests/pid-file.sh				\
  tests/latent.sh				\
  tests/logging.sh				\
  tests/logging-ENOSPC.sh			\
  tests/logging-failure.sh			\
  tests/file-creation-mask.sh			\
  tests/nice.sh					\
  tests/status-sexp.sh				\
  tests/forking-service.sh			\
  tests/one-shot.sh				\
  tests/transient.sh				\
  tests/inetd.sh				\
  tests/systemd.sh				\
  tests/security.sh				\
  tests/signals.sh				\
  tests/system-star.sh				\
  tests/close-on-exec.sh			\
  tests/daemonize.sh				\
  tests/eval-load.sh				\
  tests/power-off.sh				\
  tests/syslog-slow-output.sh			\
  tests/terminate-before-running.sh		\
  tests/unload.sh				\
  tests/batch.sh				\
  tests/service.scm				\
  tests/selinux.sh				\
  tests/services/monitoring.sh			\
  tests/services/repl.sh			\
  tests/services/timer.sh			\
  tests/services/timer-at.sh			\
  tests/services/timer-events.scm		\
  tests/services/log-rotation.sh		\
  tests/services/log-rotation-internal.scm	\
  tests/services/system-log.sh			\
  tests/services/system-log-internal.scm	\
  tests/services/system-log-self.sh		\
  tests/services/transient.sh

TEST_EXTENSIONS = .sh .scm
EXTRA_DIST += tests/lib.sh $(TESTS)

AM_TESTS_ENVIRONMENT =				\
  umask 022;					\
  unset XDG_CONFIG_HOME; unset LANGUAGE;	\
  LC_ALL=C LC_MESSAGES=C			\
  PATH="$(abs_top_builddir):$(abs_top_srcdir)/tests:$$PATH"	\
  SHELL="$(SHELL)" GUILE="$(GUILE)" CC="$(CC)"	\
  GUILE_LOAD_PATH="$(abs_top_srcdir)/modules:$(abs_top_builddir)/modules:$$GUILE_LOAD_PATH" \
  GUILE_LOAD_COMPILED_PATH="$(abs_top_srcdir)/modules:$(abs_top_builddir)/modules:$$GUILE_LOAD_COMPILED_PATH"

if HAVE_TIMEOUT
# Tests should never take more than a few seconds on modern machines.
SH_LOG_COMPILER = $(TIMEOUT) 3m $(SHELL)
else
SH_LOG_COMPILER = $(SHELL)
endif

AM_SH_LOG_FLAGS = -x -e

SCM_LOG_DRIVER =					\
  $(GUILE) --no-auto-compile -e main			\
      -L "$(top_srcdir)/modules" -L "$(top_srcdir)"	\
      -C "$(top_builddir)/modules"			\
      "$(top_srcdir)/build-aux/test-driver.scm"

AM_SCM_LOG_DRIVER_FLAGS = --brief=no

# Make sure source files are installed first, so that the mtime of
# installed compiled files is greater than that of installed source
# files.  See
# <http://lists.gnu.org/archive/html/guile-devel/2010-07/msg00125.html>
# for details.
lead_install_go_files = install-nodist_guileobjectDATA
$(lead_install_go_files): install-dist_guilemoduleDATA

leadsub_install_go_files = install-nodist_leadgosubDATA
$(leadsub_install_go_files): install-dist_leadsubDATA install-nodist_leadsubDATA

scripts_install_go_files = install-nodist_scriptsgoDATA
$(scripts_install_go_files): install-dist_scriptsDATA



# Reproducible tarball.

# Don't embed a timestamp in the gzip header.
override GZIP_ENV = --best --no-name

# Use either the time of last commit, or $SOURCE_DATE_EPOCH, or the Epoch as
# the timestamp for all the files in the tarball.
override am__tar = $${TAR-tar}			\
 --format=ustar					\
 --sort=name					\
 --mode=go=rX,u+rw,a-s				\
 --mtime=@$$(git log -1 --format="%at" || echo $${SOURCE_DATE_EPOCH:-0}) \
 --owner=0 --group=0 --numeric-owner		\
 -cf -						\
 "$$tardir"

SUBDIRS = po

ACLOCAL_AMFLAGS = -I m4

# Release artifacts: deterministic tarball (see the tar/gzip overrides
# above), SBOM, checksums, and optional detached signatures.
release-artifacts: dist
	$(top_srcdir)/build-aux/release-artifacts.sh "$(PACKAGE_VERSION)"

.PHONY: release-artifacts
