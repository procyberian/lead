# Releasing PSD Lead

This document describes how to produce verifiable release artifacts.  The
process is deliberately boring: build from a clean checkout, let the build
system create a deterministic tarball, generate an SBOM, checksum everything,
and sign the results.

## Versioning

`configure.ac` is the source of truth for the release version:

```sh
grep AC_INIT configure.ac
```

`.guix/modules/lead-package.scm` must use the same value in
`%lead-version`.  Release tags are annotated and signed:

```sh
git tag -s -a vYYYYMMDD-lead -m "PSD Lead vYYYYMMDD-lead"
git push origin vYYYYMMDD-lead
```

Verify a tag or commit before deploying:

```sh
git verify-tag vYYYYMMDD-lead
git verify-commit HEAD
```

## Reproducible builds with Guix

Dependencies are pinned by `.guix/channels.scm`.  Use that revision explicitly:

```sh
guix time-machine -C .guix/channels.scm -- build -f guix.scm
guix time-machine -C .guix/channels.scm -- shell -m .guix/manifest.scm
```

Bump the pinned commit deliberately, then run the full test suite.

## Deterministic tarball

`make dist` is already configured to be reproducible:

- `gzip --no-name` (no timestamp or original filename in the gzip header)
- sorted tar entries with a fixed mode
- `mtime` from the last commit, or `SOURCE_DATE_EPOCH` when set
- `owner=0`, `group=0`, numeric ownership

Build it from a clean tree:

```sh
git status --porcelain          # must be empty
SOURCE_DATE_EPOCH=$(git log -1 --format=%ct)
export SOURCE_DATE_EPOCH
make dist
```

The result is `lead-VERSION.tar.gz`.

## SBOM, checksums, and signatures

```sh
make release-artifacts           # dist + SBOM + SHA256SUMS
SIGN=1 make release-artifacts    # also creates .sig files
```

Or run the steps explicitly:

```sh
build-aux/make-sbom.sh lead-VERSION.sbom.spdx VERSION
sha256sum lead-VERSION.tar.gz lead-VERSION.sbom.spdx > SHA256SUMS
gpg --detach-sign --output lead-VERSION.tar.gz.sig lead-VERSION.tar.gz
gpg --detach-sign --output lead-VERSION.sbom.spdx.sig lead-VERSION.sbom.spdx
gpg --detach-sign --output SHA256SUMS.sig SHA256SUMS
```

Verification:

```sh
gpg --verify lead-VERSION.tar.gz.sig lead-VERSION.tar.gz
gpg --verify SHA256SUMS.sig SHA256SUMS
sha256sum -c SHA256SUMS
```

The SBOM is SPDX 2.3 tag-value.  It lists the source files with SHA-256
checksums and records Guile and Fibers as runtime dependencies.  Set
`GUILE_VERSION` or `FIBERS_VERSION` if those tools are not on `PATH` while
generating it.

## Release checklist

- [ ] `configure.ac` and `%lead-version` agree.
- [ ] `git status --porcelain` is empty.
- [ ] `make check` passes on a clean checkout.
- [ ] CI static checks pass (ShellCheck at error severity, Scheme reader,
      secret scan).
- [ ] Tag is annotated and signed; signature verifies with the maintainer key.
- [ ] `make release-artifacts SIGN=1` produced the tarball, SBOM,
      `SHA256SUMS`, and `.sig` files.
- [ ] Checksums and signatures verify on a second machine.
- [ ] Release notes list security-relevant changes and upgrade instructions.
- [ ] Artifacts are attached to the Codeberg release.

## Server-side settings that cannot be enforced from git

These must be applied by a repository administrator in the Codeberg UI:

- Protect the `experimental` branch: require pull requests, require review,
  require signed commits, disallow force pushes and deletion.
- Require CI to pass before merge.
- Enable secret scanning and Dependabot-style dependency alerts where
  available.
- Rename the repository from the inherited upstream name to `PSD/lead` and
  keep redirects enabled.  Git remotes alone cannot perform or verify this.

Record the date and result of these changes in the release notes.
