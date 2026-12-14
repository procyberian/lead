<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# PSD Lead License Policy

**Effective date:** December 14, 2026
**Maintainer:** PSD
**Status:** Active

## The short version

Here's the deal, no fairy dust: **new PSD code is AGPL-3.0-or-later.** The upstream
GNU Shepherd code this fork is built on stays GPL-3.0-or-later. We keep the original
copyright notices, we do not pretend we own other people's work, and we do not pretend
a license swap turns upstream code into our property.

Read this file before you copy, package, mirror, or redistribute anything from this
repository. If you need a one-line summary for your package metadata, use the SPDX
expression for the whole combined distribution: `AGPL-3.0-or-later AND GPL-3.0-or-later`
(see below for why it is not a single license stamp).

## 1. Where this codebase comes from

PSD Lead is a modified fork of **GNU Shepherd**, a service manager written in Guile by
Wolfgang Jährling, Ludovic Courtès, and many other contributors. The upstream project is
licensed under the **GNU General Public License, version 3 or later**
(`GPL-3.0-or-later`). The original `COPYING` file and the copyright headers in every
source file remain in place.

**Trademark and naming:** "GNU" and "GNU Shepherd" are names associated with the GNU
Project and the Free Software Foundation. This fork is personal, unofficial, and not
affiliated with or endorsed by the GNU Project or the upstream Shepherd maintainers.
We removed GNU product branding from our build, commands, and documentation so nobody
confuses this fork with the official package. Names that belong to third parties — for
example GNU Guile, GNU Guix, GNU/Linux, GNU/Hurd, the GNU General Public License, and
the GNU Affero General Public License — stay exactly as they are. So do upstream Guix
API identifiers such as `shepherd-root-service-type`; renaming somebody else's API is
not a branding decision, it is a bug.

## 2. License of this fork, file by file

| Part of the tree | License | Notes |
|---|---|---|
| Original upstream files, modified or unmodified | `GPL-3.0-or-later` | Original notices retained. Our changes are marked by Git history and this policy. |
| New PSD-authored code, scripts, configs, and docs | `AGPL-3.0-or-later` | Effective December 14, 2026. New files should carry an SPDX tag and an AGPL notice. |
| Historical upstream records (`NEWS`, `ChangeLog*`, `ANNOUNCE--*`, `AUTHORS`, `THANKS`) | Kept as-is | They describe upstream history and attribution. Do not rewrite them to erase provenance. |
| License texts (`COPYING`, `doc/fdl-1.3.texi`, `LICENSE-AGPL-3.0.txt`) | Unmodified | `COPYING` is GPL-3.0; `doc/fdl-1.3.texi` is the GFDL 1.3 manual license; `LICENSE-AGPL-3.0.txt` is AGPL-3.0. |
| Third-party code, e.g. `(shepherd colors)` origin from GNU Guix | Original license | Retain the upstream headers and attribution. |

**Do not change `COPYING` from GPL-3.0 to AGPL-3.0 and call it a day.** That would be a
license misrepresentation. Upstream code remains GPL-3.0-or-later unless every relevant
copyright holder grants permission to relicense it. We do not have that permission, and
this fork does not claim it.

## 3. How GPL-3.0 and AGPL-3.0 live together

GPL-3.0 §13 and AGPL-3.0 §13 allow combining GPL-3.0-covered code with AGPL-3.0-covered
code into a single combined work and conveying that work. The GPL-covered parts remain
under GPL-3.0-or-later; the AGPL-covered parts remain under AGPL-3.0-or-later; and the
network-interaction source obligation of AGPL-3.0 §13 applies to the combined work.

In plain English:

- If you run a modified PSD Lead as a network service and let other people interact with
  it, you must offer them the corresponding source code of the version you are running.
- If you hand somebody a binary or an ISO, give them the source or a written offer that
  meets GPL-3.0 and AGPL-3.0 requirements.
- Keep all copyright notices, license notices, and warranty disclaimers intact.
- Do not add restrictions on top of either license (no "non-commercial only," no
  "no forks," no extra clickwrap that narrows the rights).
- Include the installation information required by GPL-3.0 §6 / AGPL-3.0 §6 when you
  distribute user products that lock down installed versions.

The full AGPL-3.0 text is in `LICENSE-AGPL-3.0.txt`. The full GPL-3.0 text is in
`COPYING`.

## 4. What happened in the rename on `experimental`

On December 14, 2026, the `experimental` branch renamed the project identity from
"Shepherd"/"GNU Shepherd" to "Lead"/"PSD Lead": modules, commands, environment variables,
socket paths, docs, and tests now use `lead` and `LEAD_*` naming.

That rename is a branding and code-organization change. It is **not** a copyright
transfer and **not** a retroactive relicensing of upstream code. Original copyright
lines stay where they are. Attribution to GNU Shepherd stays in this policy, in
`NOTICE`, and in the historical records.

## 5. Contributions

By submitting a patch to this repository, you agree that:

1. You have the right to contribute the code under the license that applies to the file
   you are touching.
2. New code you write is licensed under `AGPL-3.0-or-later`.
3. You will keep the existing copyright and license headers intact.
4. If you use an LLM, follow `.forgejo/pull_request_template.md`: name the model, review
   the output, and test it before you ship it.

No contributor license agreement, no copyright assignment, no corporate gatekeeping.

## 6. Distribution checklist

Before you publish a tarball, package, container, ISO, or public instance:

- [ ] Source code for the exact build is available under the same terms.
- [ ] `COPYING`, `LICENSE-AGPL-3.0.txt`, `LICENSE_POLICY.md`, and `NOTICE` are included.
- [ ] Original copyright and attribution notices are untouched.
- [ ] New PSD files have the AGPL-3.0-or-later header or SPDX tag.
- [ ] Third-party dependencies and their licenses are listed in the SBOM.
- [ ] No extra restrictions are attached to the distribution.
- [ ] Network-facing deployments publish a source offer as required by AGPL-3.0 §13.
- [ ] Release artifacts are signed and verifiable.

## 7. No warranty

This repository is provided "AS IS," without warranty of any kind, express or implied,
including but not limited to the warranties of merchantability, fitness for a particular
purpose, and noninfringement. See `COPYING` and `LICENSE-AGPL-3.0.txt` for the exact
legal text. If you need a lawyer's opinion for your jurisdiction, hire one; this file is
a project policy, not legal advice.
