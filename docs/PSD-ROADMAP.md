<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# PSD Roadmap

**Status:** Draft v0.1 · **Owner:** PSD · **Companion:** [`PSD-ARCHITECTURE.md`](PSD-ARCHITECTURE.md)
**License:** AGPL-3.0-or-later for new PSD work; upstream-derived code stays GPL-3.0-or-later. See `LICENSE_POLICY.md`.

> This is an unofficial personal fork of GNU Shepherd. It is not affiliated with the
> GNU Project or the upstream Shepherd maintainers. PSD Lead is the name of this fork.

---

## 0. The deal

We are not going to build 100 packages, a federated news network, a desktop environment,
a cloud platform, and an ISO pipeline in one quarter. That is not a roadmap; that is a
wish list with a calendar taped to it.

Here is the deal: **ship one vertical slice end to end**, then widen it. The slice is:

> GNOME top bar shows real Lead service health and real news items. The hub stores
> them, survives a restart, and Lead brings it back when it dies.

If that works, we have earned the right to build the rest. If it does not, no amount of
federation architecture will save us.

**Definition of done for any phase:** code merged, tests green, docs updated, and a
person other than the author can run it from a clean checkout.

---

## 1. North star

A free, local-first communication and operations cockpit for a Debian/GNOME desktop and
for self-hosted servers:

- One panel indicator for service health, news, and messages.
- Federation with partners without handing them the keys to the local system.
- Infrastructure kits for Nextcloud, Forgejo, CI/CD, storage, and ISO builds.
- A package set with a real criticality model, not a vanity count.
- Security that is designed in, not bolted on after the first incident.

**What we are not:** Windows 11 with a free-software sticker. No ads, no store
lock-in, no telemetry defaults, no "you must be online to use your computer."

---

## 2. Workstreams

| ID | Workstream | Owns | Primary outputs |
|---|---|---|---|
| W0 | Core & Lead | This repo | `herd --json`, service definitions, event hook, tests |
| W1 | Hub | `psd-hubd` | ingest, store, normalize, route, D-Bus/HTTP API |
| W2 | Desktop | `gnome-shell-extension-psd` | panel indicator, menu, notifications |
| W3 | Communications | `psd-hubd/connectors` | RSS, Matrix, IRC, mail, telephony |
| W4 | Federation | `psd-hubd/federation` | ActivityPub actor, signatures, moderation |
| W5 | Infrastructure | `psd-cloud`, `psd-forge` | Nextcloud, Forgejo, CI, storage, ISO |
| W6 | Security | `psd-security` | threat model, hardening, SBOM, signing, lab |
| W7 | Distribution | `psd-meta` | Debian/Guix packages, metapackages, docs |

A solo maintainer wears all eight hats. That is fine. The point of the workstreams is to
keep the hats from colliding: do not debug federation while pretending to work on the
panel icon.

---

## 3. Phase plan

Timeline is relative. These are sequence gates, not promises. If a gate slips, cut scope,
not quality.

### Phase 0 — Foundation (weeks 1–2)

**Goal:** prove the plumbing. Nothing user-facing beyond a status indicator.

Deliverables:

- `docs/PSD-ARCHITECTURE.md` and this roadmap, reviewed and committed.
- Build environment documented: Guix manifest and Debian dependency list
  (`guile-3.0`, `guile-fibers`, `pkg-config`, `autoconf`, `automake`, `gettext`).
- `make check` green on a clean checkout.
- `herd --json` for `status` and `status SERVICE`, with tests in `tests/`.
- `psd-lead-bridge` skeleton: reads `herd --json`, exposes
  `org.psd.Lead1.ListServices()` and `ServiceStateChanged`.
- GNOME extension skeleton: panel indicator shows live service count and state.
- Fake news source: one JSON file, rendered in the menu, no DB yet.

**Exit criteria:**

- A clean machine can run the bridge and see service state change when a test service is
  started/stopped.
- The extension never blocks the shell; a daemon kill test shows a stale badge, not a
  freeze.
- `herd --json` output has a versioned schema and a test fixture.

**Risks:** Fibers/pkg-config setup on Debian; GNOME extension development loop is slow.
Mitigation: use a disposable VM and a `gnome-extensions` reload script from day one.

---

### Phase 1 — News MVP (weeks 3–6)

**Goal:** real content, real storage, real panel behavior.

Deliverables:

- RSS/Atom connector with per-feed backoff, ETag/Last-Modified, dedupe by URL + hash.
- SQLite schema from the architecture doc, WAL mode, migrations.
- Normalizer, scorer, and read/unread state.
- D-Bus `GetNews`, `GetUnreadCount`, `MarkRead`; `NewsAdded` signal.
- Extension: top-three menu, unread badge, mark-read, open-in-browser (allowlisted
  schemes only), mute toggle.
- Package/CVE analyzer v0:
  - Debian: `apt-cache depends` / `rdepends` for the first 20 critical packages.
  - Feed: OSV and NVD adapters.
  - Output: `package`-tagged news items with severity.
- Structured logging and `/healthz`.

**Exit criteria:**

- 10 real feeds ingest without duplicates for 7 days.
- 1,000 items stored with full-text search; cold start under 2 seconds.
- Hub memory under 150 MiB; extension memory delta under 10 MiB.
- Package news correctly flags one known CVE fixture and one clean package.
- Kill `psd-hubd`; Lead restarts it; the panel recovers without a shell restart.

**Risks:** feed weirdness (encodings, broken XML), CVE feed rate limits, scope creep into
"read it later" features. Mitigation: fixtures, caching, and a hard "no" list.

---

### Phase 2 — Communications (weeks 7–14)

**Goal:** one inbox, not five apps.

Deliverables:

- Matrix connector: read rooms, send messages, E2E support scoped explicitly.
- IRC connector: read/write, SASL, reconnect/backoff.
- Mail connector: IMAP read + SMTP send; JMAP behind a feature flag.
- Unified inbox model: `message` view on top of `news_item`, with thread hints.
- Notification policy engine: priority, quiet hours, per-source routing.
- Thunderbird hardening package: `policies.json`, OpenPGP/S-MIME guidance, remote-content
  blocking, ESR channel, minimal extension allowlist.
- Secrets: libsecret/age integration; no plaintext tokens in config.

**Exit criteria:**

- Send and receive on Matrix, IRC, and mail from one UI.
- Policy tests cover quiet hours, severity routing, and mute.
- Credentials never appear in logs or crash dumps (grep test in CI).
- A connector crash is isolated; other connectors keep running.

**Risks:** Matrix E2E complexity, mail provider quirks, OAuth churn. Mitigation: ship
password/app-password paths first; OAuth later. Do not promise E2E for every room on day
one.

---

### Phase 3 — Federation (weeks 15–24)

**Goal:** partners, not just feeds.

Deliverables:

- ActivityPub actor for the hub: WebFinger, inbox/outbox, HTTP Signatures.
- Follow/accept/reject flows; allowlist and blocklist.
- Relay/cache layer, pagination, backpressure, rate limits.
- Moderation: report, mute, defederate, audit log.
- Partner onboarding doc and a test node.
- Scale test: 100 peers, 10k items/day, bounded memory.

**Exit criteria:**

- Two nodes exchange signed items; a tampered signature is rejected.
- Defederation takes effect within one sync cycle and is visible in the UI.
- No SSRF: private IP ranges and metadata endpoints are blocked (tested).
- Backpressure test shows no unbounded queue growth.

**Risks:** federation abuse, spam, legal exposure. Mitigation: opt-in federation,
allowlist-first, moderation before public registration, documented abuse contact.

---

### Phase 4 — Delivery and telephony (weeks 25–32)

**Goal:** reach the user when the desktop is closed.

Deliverables:

- SMTP delivery with DKIM signing and retry/backoff.
- SMS via ModemManager (GSM modem) and/or SIP gateway (Asterisk/FreeSWITCH).
- Call notifications via SIP; no emergency-call promises.
- Consent and opt-in model; per-channel rate limits; audit trail.
- Template system for alerts (package CVE, service down, partner message).

**Exit criteria:**

- A critical CVE item reaches mail and SMS in a lab setup.
- Opt-out is respected immediately and logged.
- Failure of the SMS gateway does not block desktop delivery.
- No credential or message body in gateway logs.

**Risks:** hardware availability, carrier rules, legal interception, cost. Mitigation:
SIP-first lab, bring-your-own gateway, explicit non-goals for emergency services.

---

### Phase 5 — Cloud kit (weeks 33–40)

**Goal:** other people can host Nextcloud without calling us at 2 a.m.

Deliverables:

- Nextcloud deployment kit: Podman/Compose and native PHP-FPM variants.
- PostgreSQL, Redis, TLS (step-ca/Let's Encrypt), backups (restic), monitoring.
- Lead service definitions for each component or a single supervised stack.
- Multi-tenant guidance: separate instances, cgroups, quotas, upgrade/rollback.
- Restore drill documented and tested.

**Exit criteria:**

- Fresh install to working Nextcloud in under 30 minutes on a clean VM.
- Backup restore drill passes; data integrity checked.
- Upgrade and rollback paths tested on a snapshot.
- No secrets in the repo; generated at deploy time.

**Risks:** PHP/Nextcloud upgrade pain, resource limits, support burden. Mitigation:
pin versions, stage upgrades, publish a support matrix.

---

### Phase 6 — Forge, CI, storage, ISO (weeks 41–52)

**Goal:** a build pipeline that produces signed, reproducible artifacts.

Deliverables:

- Forgejo deployment + mirror strategy (Codeberg, GitHub, GitLab, SourceHut, Disroot).
- CI: Forgejo Actions or Woodpecker with isolated runners.
- Object storage: Garage/MinIO, backup policy.
- ISO build: `mkosi` for Debian-based images (and a Guix System path).
- Signing: minisign/Sigstore; SBOM (CycloneDX); reproducible-build checks.
- Templates for orgs, developers, and hobbyists to fork and customize.

**Exit criteria:**

- One command builds an ISO from a clean checkout.
- Two builds produce identical hashes (or a documented, minimized diff).
- Artifacts are signed and verified in CI; unsigned artifacts fail the release gate.
- A partner can mirror the repo and build without private credentials.

**Risks:** reproducible builds are hard, runner security, storage costs. Mitigation:
start with signed-but-not-fully-reproducible, then tighten. Never ship unsigned.

---

### Phase 7 — Security program (continuous, formalized after Phase 3)

**Goal:** stop pretending security is a phase.

Deliverables:

- Threat model reviewed each phase; STRIDE or equivalent.
- Hardening packages: AppArmor/SELinux profiles, auditd/AIDE, sysctl baseline.
- Supply chain: lockfiles, dependency review, SBOM diffing, CVE SLA.
- Separate `psd-security-lab` for authorized pentesting and exploit development.
- Disclosure policy, security contact, incident response runbook.
- Penetration test before public hosting; retest after major changes.

**Exit criteria:**

- Critical CVE response under 7 days; high under 30 days.
- No default image ships offensive tooling.
- Every network-facing service has authn, authz, rate limits, and audit logs.
- Incident drill executed and documented.

**Risks:** burnout, false confidence, legal overreach. Mitigation: external review,
written authorization for all testing, keep the lab off production networks.

---

## 4. The 100-package plan

One hundred is a target, not a starting line. Start with 15 packages that matter, then
grow by pull, not by decree.

### 4.1 Tiers

| Tier | Count target | Examples | Bar |
|---|---|---|---|
| T0 — Core | 10 | Lead, hub, bridge, extension, common lib | Owned, tested, signed, CVE SLA |
| T1 — Communication | 20 | RSS, Matrix, IRC, mail, notifications, telephony | Integration tests, threat review |
| T2 — Infrastructure | 20 | Nextcloud, Forgejo, CI, storage, backup, monitoring | Deploy + restore drill |
| T3 — Desktop | 15 | GNOME settings, theme, installer, fonts, defaults | Clean install test |
| T4 — Security | 15 | hardening, SBOM, signing, audit, lab | Reviewed, documented |
| T5 — Developer | 20 | ISO build, SDK, templates, linters, docs | Reproducible build |

### 4.2 What "critical" means

A package is critical if any of these is true:

- It runs as PID 1 or supervises other services.
- It holds signing keys, credentials, or update authority.
- It is network-facing and parses untrusted input.
- It is in the default desktop image and handles user data.
- It is a build dependency for the ISO or release pipeline.

Critical packages get: an owner, a threat model, integration tests, a CVE watch, signed
releases, and a rollback plan. Non-critical packages get: tests, a license check, and a
maintainer. Do not apply T0 process to a font package; that is how projects die.

### 4.3 Package intake checklist

- License compatible with GPL-3.0-or-later distribution.
- Upstream is alive or the fork is explicitly owned.
- Build is reproducible enough to sign.
- No bundled binaries without provenance.
- Security contact and update path documented.
- Packaged for Debian and/or Guix, with tests in CI.
- Removal plan: who kills it if it becomes abandoned?

### 4.4 Cadence

- Weekly: triage, CI health, security queue.
- Monthly: package review, dependency graph report, news digest.
- Quarterly: kill list review. If a package has no users and no owner, archive it.

The package/dependency news feature is not a side quest. It is the management dashboard
for this whole plan. Build it early.

---

## 5. Milestones and gates

| Milestone | Gate | Ship/no-ship question |
|---|---|---|
| M0 | Phase 0 exit | Can a stranger run the bridge + extension from a clean checkout? |
| M1 | Phase 1 exit | Does the panel show real news without freezing or lying? |
| M2 | Phase 2 exit | Can I live in one inbox for a week? |
| M3 | Phase 3 exit | Can two partners federate without trusting each other blindly? |
| M4 | Phase 4 exit | Does a critical alert reach me when the laptop is closed? |
| M5 | Phase 5 exit | Can someone else host Nextcloud without me? |
| M6 | Phase 6 exit | Can a partner build and verify an ISO without private keys? |
| M7 | Security gate | Would I bet my own data on the default image? |

No gate, no next phase. Cut scope instead of skipping the gate.

---

## 6. Metrics that matter

- **Build health:** `make check` pass rate; flaky test count (target: zero tolerated,
  quarantined within 24 hours).
- **Security:** time to patch critical/high CVEs; number of unsigned artifacts (target:
  zero).
- **Reliability:** hub crash-free hours; restart-to-healthy time; delivery failure rate.
- **Performance:** panel latency p95; hub RSS; sync lag p95.
- **Adoption (honest):** weekly active installs you can actually count without
  telemetry (downloads, repo clones, self-reported).
- **Maintainer load:** open issues older than 30 days; PR review time; number of
  packages without an owner.

Vanity metrics (lines of code, package count without tiers, GitHub stars) do not go on
the dashboard.

---

## 7. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Scope explosion | Nothing ships | Phase gates, kill list, one vertical slice |
| systemd/GNOME coupling on Debian | Broken sessions | Coexist first; Guix track for PID 1 ambitions |
| Federation abuse | Legal/reputational | Allowlist, moderation, abuse contact, defederation |
| Maintainer burnout | Project dies | Ruthless scope, documented processes, no 24/7 support promise |
| Supply chain compromise | Severe | Lockfiles, SBOM, signing, isolated runners |
| Telephony/hardware variance | Feature stalls | SIP-first lab, BYO gateway, explicit limits |
| Legal/compliance (GDPR/KVKK, content) | Fines/blocking | Data minimization, retention policy, takedown process |
| Upstream drift | Painful rebases | Keep core patches small, isolate PSD modules |

---

## 8. First two weeks: concrete checklist

**Week 1**

- [ ] Commit `docs/PSD-ARCHITECTURE.md` and `docs/PSD-ROADMAP.md`.
- [ ] Document the dev environment for Debian and Guix in `docs/DEVELOPMENT.md`.
- [ ] Get `autoreconf -vfi && ./configure && make && make check` green on a clean VM.
- [ ] Add a `herd --json` design note: schema, compatibility, tests.
- [ ] Create `psd-lead-bridge` repo/dir with a stub D-Bus service.
- [ ] Create `gnome-shell-extension-psd` with a panel indicator and a mock menu.

**Week 2**

- [ ] Implement `herd --json status` and `status SERVICE`; add fixtures.
- [ ] Bridge: `ListServices`, `GetService`, poll loop, cache, backoff.
- [ ] Extension: consume real bridge data; show state changes; handle bridge offline.
- [ ] Add a fake news JSON file and render it in the menu.
- [ ] Write the first end-to-end test: start service → bridge sees it → D-Bus signal.
- [ ] Record a 3-minute demo. If the demo is boring and reliable, Phase 0 is done.

---

## 9. Backlog seed

Ready-to-file issues:

1. **core:** `herd --json` output schema v1 and compatibility tests.
2. **core:** stable status vocabulary for bridge consumers.
3. **bridge:** allowlist for start/stop; reject unknown services.
4. **bridge:** peer credential check on D-Bus calls.
5. **extension:** async D-Bus proxy with timeout and offline state.
6. **extension:** unread badge and mark-read flow.
7. **hub:** SQLite schema + migrations + WAL.
8. **hub:** RSS connector with ETag/Last-Modified and dedupe.
9. **hub:** OSV/NVD adapters and package criticality mapping.
10. **hub:** JSON schema validation at D-Bus/HTTP boundaries.
11. **docs:** threat model v0 for hub + bridge + extension.
12. **ci:** Debian and Guix build jobs; artifact signing gate.

---

## 10. Closing note

New York style, plain English: **pick the smallest thing that proves the whole idea, build
it well, and put it in front of a real user.** The rest is execution.

The city does not get built by arguing about the skyline. It gets built block by block.
Start with the block.
