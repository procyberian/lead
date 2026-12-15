<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Security Policy

PSD Lead is an unofficial fork of GNU dmd that can run as a per-user service
manager or as PID 1.  Because it supervises other processes and typically runs
with elevated privileges, we take security reports seriously and handle them
with care.

## Supported versions

| Branch / version | Supported |
|---|---|
| `experimental` (development) | Yes, security fixes land here first |
| Latest release tag on `experimental` | Yes |
| Older release tags | No; upgrade to the latest tag |

PSD Lead is developed on the `experimental` branch.  Tags and releases are
created from it; see `CHANGELOG`-style history in `ChangeLog` and `git log`.

## Reporting a vulnerability

**Please do not open a public issue for security problems.**

Preferred channel: open a private security advisory on Codeberg:

<https://codeberg.org/PSD/lead/security/advisories/new>

If private advisories are unavailable, email the maintainer:

- **Email:** `mert.gor@dynacore.tr`
- **GPG key fingerprint:**
  `6290 8643 4422 5C63 7B1C  9C00 000E 76AA F4D3 0D58`

Please include:

1. A description of the issue and its impact.
2. The affected version, tag, or commit.
3. Reproduction steps or a proof of concept.
4. Any suggested fix, if you have one.
5. Whether you want to be credited, and under what name.

## What to expect

- **Acknowledgement:** within 7 days.
- **Initial assessment:** within 14 days.
- **Fix and disclosure:** coordinated with you; we aim for 90 days or less,
  sooner for actively exploited issues.
- We will credit reporters in the advisory and release notes unless asked not
  to.

## Scope

In scope:

- The `lead` daemon, including when running as PID 1.
- The `herd` control client and the control protocol.
- Socket and endpoint handling, including socket permissions and peer
  authentication.
- Service privilege handling (`#:user`, `#:group`, supplementary groups).
- The logger and log rotation code.
- SELinux integration.
- The build system, Guix packaging, and release pipeline.
- The Texinfo manual and shell completions where they affect safety.

Out of scope:

- Issues that require the reporter to already have root or equivalent access.
- Bugs inherited unchanged from upstream GNU dmd; please report those upstream,
  though we are happy to coordinate a fix here as well.
- Third-party dependencies and their vulnerabilities; report them to their
  maintainers (we will still track them).
- Misconfiguration that the documentation explicitly warns against.

## Operator hardening checklist

- Keep the control socket directory private: it must be owned by the user
  running `lead` and have mode `0700`.  Do not run with `--insecure` in
  production.
- Do not expose the REPL service to other users.  Its socket is created with
  mode `0600`, and its directory is checked with the same policy as the main
  socket.
- Leave the default service environment filtering in place, or set
  `default-environment-variables` explicitly for privileged services.  Do not
  pass credentials through the inherited environment.
- Keep configuration files owned by the account running `lead` and not
  writable by group or others (`0644`/`0600` at most).  `lead` refuses to load
  files that fail this check.
- Protect log files.  They are created with mode `0600`; log directories should
  be `0700`.
- Verify signed tags and commits before deploying:

  ```sh
  git verify-tag v20261214-lead
  git verify-commit HEAD
  ```

- Build from a pinned Guix channel revision or a signed release tarball.
- Enable SELinux confinement where available.

## Disclosure policy

We follow coordinated disclosure.  Once a fix is available, we publish an
advisory with affected versions, impact, and upgrade instructions.  We may
delay details for a short period to give operators time to upgrade.
