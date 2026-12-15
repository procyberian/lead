<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# PSD Architecture

**Status:** Draft v0.1 · **Owner:** PSD · **Audience:** maintainers, contributors, operators
**Scope:** The PSD desktop and service platform built around a personal fork of GNU dmd.
**License:** New PSD code and this document are AGPL-3.0-or-later; upstream-derived code is GPL-3.0-or-later. See `LICENSE_POLICY.md`.

> **Read this first:** This is an unofficial personal fork of GNU dmd. It is not
> affiliated with, endorsed by, or supported by the GNU Project or the upstream
> maintainers. PSD Lead is the name of this fork.

---

## 1. The one-screen version

Lead supervises processes. It does not read your mail, fetch your news, talk to
Matrix, or paint pixels in the GNOME top bar. That is the whole game.

The PSD platform is a small set of daemons and one GNOME Shell extension:

- **Lead** owns service state: start, stop, restart, respawn, dependencies, logs.
- **`psd-hubd`** owns content and communication: feeds, messages, notifications, routing.
- **`psd-lead-bridge`** translates between Lead's Unix-socket protocol and D-Bus.
- **GNOME Shell extension** owns presentation: a panel indicator, a menu, and notifications.
- **Infrastructure kits** own the server side: Nextcloud, Forgejo, CI, storage, ISO builds.

If a feature needs to know about RSS, ActivityPub, IMAP, or D-Bus, it does **not** belong
in Lead's core. Keep the core boring. Put the excitement in daemons that can crash
without taking PID 1 down with them.

---

## 2. Goals and non-goals

### Goals

1. **One place to see the system.** Service health, news, messages, and alerts in the
   GNOME top bar without opening five apps.
2. **A real service model.** Everything long-running is a Lead service with a
   dependency graph, restart policy, and logs.
3. **Local-first.** A laptop with no network still works. Federation is additive.
4. **Open protocols.** RSS/Atom, ActivityPub, Matrix, IRC, IMAP/JMAP, SMTP, CalDAV/CardDAV,
   D-Bus, HTTP. No invented protocol where a standard already exists.
5. **Composable.** Partners can run their own nodes. Users can write connectors.
6. **Secure defaults.** Least privilege, signed updates, no remote code execution from
   a feed item, no shell extension with root.
7. **Debian and Guix paths.** Ship on Debian for reach; support Guix System for full
   Lead-as-PID-1 control.

### Non-goals

- Replacing systemd on Debian desktops in phase one.
- Forking Nextcloud, Forgejo, Matrix, or Thunderbird. We integrate and package; we do
  not maintain those codebases.
- Shipping offensive security tooling in the default desktop image.
- A proprietary store, telemetry pipeline, or ad-supported feed.
- Putting the hub's data model inside Lead.

---

## 3. System context

```
┌────────────────────────────────────────────────────────────────────┐
│ GNOME Shell (user session)                                         │
│  ┌──────────────────────────────┐                                  │
│  │ psd-hub extension (GJS)      │  panel indicator, menu, banners  │
│  └──────────────┬───────────────┘                                  │
└─────────────────┼──────────────────────────────────────────────────┘
                  │ D-Bus (session bus): org.psd.Hub1
┌─────────────────▼──────────────────────────────────────────────────┐
│ psd-hubd                                                           │
│  connectors: RSS/Atom · ActivityPub · Matrix · IRC · IMAP/JMAP     │
│              SMTP · SMS/SIP · package/CVE feeds                    │
│  core: ingest → normalize → store → rank → route → expose          │
│  store: SQLite (single user) / PostgreSQL (server)                 │
└───────────┬───────────────────────────────────┬────────────────────┘
            │ Unix socket, S-expression         │ HTTP / D-Bus
┌───────────▼───────────────────┐   ┌───────────▼────────────────────┐
│ psd-lead-bridge               │   │ Infrastructure services         │
│  Lead protocol ⇄ D-Bus        │   │ Nextcloud · Forgejo · CI        │
└───────────┬───────────────────┘   │ object storage · ISO builder    │
            │                       └─────────────────────────────────┘
┌───────────▼────────────────────────────────────────────────────────┐
│ Lead (PID 1 on Guix System, user service manager on Debian)         │
│  service registry · dependency graph · respawn · logs · settings    │
└─────────────────────────────────────────────────────────────────────┘
```

**Trust boundaries:**

- The GNOME Shell extension is untrusted UI code. It gets a narrow D-Bus surface.
- `psd-hubd` is untrusted with respect to the network. It parses hostile input.
- Lead is trusted. It runs as PID 1 or as the user's service manager. Do not feed it
  arbitrary user content.
- Infrastructure services are separate failure domains. A broken Nextcloud upgrade must
  not break the desktop session.

---

## 4. Design principles

1. **Lead runs the herd, not the zoo.** Supervision only.
2. **One daemon, one job.** A connector crash must not take down the hub.
3. **D-Bus is the front door; the Unix socket is the back door.** The extension talks
   D-Bus. The bridge talks Lead's socket. Do not cross the streams.
4. **JSON at the edges, typed data inside.** D-Bus signatures are painful for evolving
   payloads. Use JSON strings at the boundary and validate on both sides.
5. **Local-first, federated second.** The local database is the source of truth. Remote
   nodes are peers, not dependencies.
6. **Standards over inventions.** ActivityPub, not "PSD protocol." RSS/Atom, not a custom
   feed format.
7. **Least privilege, signed artifacts.** No root in the UI. No unsigned updates.
8. **Boring core, fast edges.** Keep Lead close to upstream. Put churn in plugins.
9. **If it cannot be tested, it is not done.** Every service gets a test. Every protocol
   adapter gets a fixture.
10. **No hand-waving.** If a phase has no exit criteria, it is a wish, not a plan.

---

## 5. Components

| Component | Repo / package | Language | Process | Failure domain |
|---|---|---|---|---|
| Lead fork | `lead/` (this repo) | Guile Scheme | PID 1 or user manager | System/session supervision |
| Lead bridge | `psd-lead-bridge/` | Python or GJS | User daemon | Service status translation |
| Hub daemon | `psd-hubd/` | Python (MVP), Rust/Go later if needed | User/system daemon | Content, messaging, routing |
| RSS/Atom connector | `psd-hubd/connectors/rss` | Python | In-process task or worker | Feed ingestion |
| ActivityPub connector | `psd-hubd/connectors/activitypub` | Python | In-process/worker | Federation |
| Matrix connector | `psd-hubd/connectors/matrix` | Python (matrix-nio) | Worker | Chat |
| IRC connector | `psd-hubd/connectors/irc` | Python | Worker | Chat |
| Mail connector | `psd-hubd/connectors/mail` | Python (IMAP/JMAP) | Worker | Mail ingest/send |
| SMS/SIP gateway | `psd-hubd/connectors/telephony` | Python + Asterisk/ModemManager | External service | Telephony |
| GNOME extension | `gnome-shell-extension-psd/` | GJS | Shell extension | UI |
| Cloud kit | `psd-cloud/` | Guix/Ansible/Compose | Services | Hosting |
| Forge kit | `psd-forge/` | Guix/Ansible/Compose | Services | Git/CI/storage |
| Security kit | `psd-security/` | Guix/scripts/docs | Services/tooling | Hardening/audit |
| Meta packages | `psd-meta/` | Guix/Debian packaging | N/A | Distribution |

**Language policy:** Start with Python for `psd-hubd` and its connectors. It has the best
library coverage for RSS, Matrix, IMAP, ActivityPub, and D-Bus. Do not rewrite in Rust
because it sounds cool. Rewrite only when profiling proves a bottleneck.

### 5.1 Lead fork: what changes

Keep the diff small and auditable:

- `herd --json` for `status`, `status SERVICE`, and `log`.
- Optional: a `status-changed` hook or event socket so the bridge does not poll.
- PSD service definitions live in a separate module, not in `service.scm`:
  `modules/lead/service/psd-hub.scm`, `psd-bridge.scm`, etc.
- Tests for every new behavior under `tests/`.

**Do not add:** D-Bus, HTTP, feed parsing, database code, or GNOME-specific logic.

Example service definition (shape, not final code):

```scheme
(service '(psd-hub)
  #:start (make-forkexec-constructor
           '("psd-hubd" "--config" "/etc/psd/hub.toml"))
  #:stop (make-kill-destructor)
  #:respawn? #t)
```

On Debian, run Lead as a **user service manager** first. On Guix System, it is
already PID 1. Two tracks, one codebase, no fantasy about replacing systemd on Debian
in phase one.

### 5.2 Lead bridge

Responsibilities:

- Read Lead's Unix socket (`herd` protocol).
- Expose `org.psd.Lead1` on the session bus.
- Cache the last known state; fail soft when Lead is unavailable.
- Never execute arbitrary commands from D-Bus callers. Allowlist `start`, `stop`,
  `restart`, and `status` on named services only.

MVP strategy: poll `herd --json status` every 2 seconds with backoff. Phase 0.5: add a
proper event stream if polling proves too noisy. Do not block the shell.

### 5.3 Hub daemon

Pipeline:

```
connector → raw item → normalizer → dedupe → scorer → store → router → API/notify
```

- **Connectors** are isolated workers with per-connector state and backoff.
- **Normalizer** maps every source to one `news_item` shape.
- **Dedupe** uses canonical URL + content hash + source ID.
- **Scorer** ranks by recency, source trust, package criticality, and user rules.
- **Store** is SQLite in WAL mode for single-user; PostgreSQL for shared deployments.
- **Router** applies notification policy: quiet hours, priority, channel (desktop,
  mail, SMS, phone).
- **API** exposes D-Bus locally and HTTP for partners.

### 5.4 GNOME Shell extension

- Add an indicator with `Main.panel.addToStatusArea("psd-hub", indicator, 0, "right")`.
  Do not monkey-patch `centerBox` or replace the clock. Fragile shell internals are how
  extensions get broken every GNOME release.
- Use `Gio.DBusProxy` asynchronously. No synchronous calls, no large payload parsing in
  the shell process.
- Show: unread count, top three items, service health, and a "mute" control.
- Notifications: `Main.notify()` for high-priority items; batch the rest.
- The extension must degrade gracefully: no daemon, no bridge, or no D-Bus means a
  neutral icon and a clear error in the menu.

---

## 6. Repository layout

Start as a monorepo. Split only when a component needs its own release cadence or
access control. A solo maintainer with eight repos is a solo maintainer with eight
backup problems.

```
psd/
├── lead/                     # this fork (core, minimal patches)
├── psd-hubd/
│   ├── psd_hubd/
│   │   ├── core/                 # store, normalize, route
│   │   ├── connectors/           # rss, activitypub, matrix, irc, mail, telephony
│   │   ├── api/                  # dbus, http
│   │   └── cli.py
│   ├── tests/
│   └── pyproject.toml
├── psd-lead-bridge/
├── gnome-shell-extension-psd/
├── psd-cloud/
├── psd-forge/
├── psd-security/
├── psd-meta/
└── docs/
    ├── PSD-ARCHITECTURE.md
    └── PSD-ROADMAP.md
```

---

## 7. Interfaces

### 7.1 D-Bus API (local desktop)

Service: `org.psd.Hub1` · Object: `/org/psd/Hub`

| Member | Kind | Signature | Notes |
|---|---|---|---|
| `GetNews` | method | `s u → s` | cursor, limit; returns JSON array |
| `GetServiceStatus` | method | `s → s` | service name; returns JSON |
| `StartService` | method | `s → b` | allowlisted service only |
| `StopService` | method | `s → b` | allowlisted service only |
| `MarkRead` | method | `s → b` | item ID |
| `GetUnreadCount` | method | `→ u` | cheap polling for the panel |
| `SetPolicy` | method | `s → b` | JSON policy document |
| `NewsAdded` | signal | `s s s` | id, title, severity |
| `ServiceStateChanged` | signal | `s s` | name, state |
| `UnreadCountChanged` | signal | `u` | panel badge |

**Rule:** complex payloads are JSON strings. Validate schema version on both ends.
Reject unknown fields? No — ignore unknown fields, but reject invalid types and oversized
payloads (cap at 1 MiB per call).

### 7.2 Lead bridge API

Service: `org.psd.Lead1` · Object: `/org/psd/Lead`

- `ListServices() → s` (JSON array)
- `GetService(s) → s` (JSON object)
- `Start(s)`, `Stop(s)`, `Restart(s) → b`
- `ServiceStateChanged(s name, s state)` signal

The bridge maps Lead statuses to a small stable vocabulary:
`stopped`, `starting`, `running`, `stopping`, `failed`, `unknown`.

### 7.3 HTTP API (partners and remote clients)

Base: `/api/v1`

- `GET /news?cursor=&limit=&tag=&source=`
- `GET /news/{id}`
- `POST /news/{id}/read`
- `GET /sources`
- `GET /healthz`, `GET /readyz`
- `GET /.well-known/webfinger`
- ActivityPub endpoints for the hub actor.

Auth: bearer tokens for users; HTTP Signatures for federated peers; mTLS optional for
private partner links. Rate-limit everything. Log auth failures without leaking tokens.

### 7.4 Data model (SQLite/PostgreSQL)

```sql
CREATE TABLE source (
  id            TEXT PRIMARY KEY,
  kind          TEXT NOT NULL,          -- rss, activitypub, matrix, irc, mail, package
  name          TEXT NOT NULL,
  config_json   TEXT NOT NULL,
  trust         REAL NOT NULL DEFAULT 0.5,
  enabled       INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE news_item (
  id            TEXT PRIMARY KEY,
  source_id     TEXT NOT NULL REFERENCES source(id),
  external_id   TEXT,
  url           TEXT,
  title         TEXT NOT NULL,
  summary       TEXT,
  body          TEXT,
  author        TEXT,
  published_at  INTEGER NOT NULL,
  fetched_at    INTEGER NOT NULL,
  tags_json     TEXT NOT NULL DEFAULT '[]',
  severity      TEXT NOT NULL DEFAULT 'info',
  package       TEXT,
  content_hash  TEXT NOT NULL,
  read          INTEGER NOT NULL DEFAULT 0,
  raw_json      TEXT
);

CREATE TABLE delivery (
  id            TEXT PRIMARY KEY,
  item_id       TEXT NOT NULL REFERENCES news_item(id),
  channel       TEXT NOT NULL,          -- desktop, mail, sms, phone
  state         TEXT NOT NULL,          -- pending, sent, failed, suppressed
  attempts      INTEGER NOT NULL DEFAULT 0,
  last_error    TEXT,
  created_at    INTEGER NOT NULL
);

CREATE TABLE connector_state (
  connector     TEXT PRIMARY KEY,
  cursor        TEXT,
  last_success  INTEGER,
  last_error    TEXT,
  backoff_until INTEGER
);
```

Indexes: `news_item(published_at DESC)`, `news_item(read)`, `news_item(content_hash)`,
full-text search on title/summary where available (SQLite FTS5, PostgreSQL `tsvector`).

---

## 8. Deployment topologies

### 8.1 Single laptop

- Lead manages user services (or the OS uses systemd and Lead manages PSD
  daemons under it).
- SQLite + WAL.
- Session D-Bus.
- GNOME extension talks to `psd-hubd` locally.
- No inbound network ports by default.

### 8.2 Home server

- Lead as PID 1 on Guix System, or systemd on Debian with Lead supervising
  application services.
- PostgreSQL, local object storage, backups.
- HTTPS via step-ca or Let's Encrypt.
- Hub can federate outbound; inbound only for explicitly enabled services.

### 8.3 Organization / partner node

- PostgreSQL with replication or managed HA.
- Object storage (Garage/MinIO).
- Forgejo + CI runners in isolated networks.
- mTLS or signed HTTP between partners.
- Monitoring, audit logs, and a documented incident response path.

---

## 9. Security model

### Threat model (starter)

| Threat | Vector | Control |
|---|---|---|
| Malicious feed item | HTML/JS injection, huge payload | Sanitize, strip scripts, size caps, render as plain text in shell |
| Hostile federated peer | Spam, spoofed signatures, SSRF | Verify HTTP Signatures, allowlist, rate limits, block private IP ranges |
| Compromised connector | Arbitrary code in process | Per-connector worker, least privilege, no secrets in logs |
| Malicious D-Bus caller | Start arbitrary service, read mail | Session bus only, allowlist methods, peer credential checks |
| Shell extension bug | Crash the session | No blocking I/O, try/catch, feature flags, disable switch |
| Supply chain | Tainted dependency or update | Lockfiles, SBOM, signed releases, reproducible builds |
| Local disk theft | Mail/news/credentials at rest | Full-disk encryption, secrets in libsecret/age, optional DB encryption |

### Hardening implemented in this fork

- The control socket file is created with mode `0600`, and its directory must
  be owned by the current user and mode `0700` unless `--insecure` is used.
- Service endpoint socket files default to `0600`; services that must be
  reachable by other users (for example the system log socket) request wider
  permissions explicitly.  The REPL service follows the same secure-directory
  policy as the main control socket.
- Configuration files are only loaded when they are regular files owned by the
  effective user and not writable by group or others.  Generated user
  configuration files are created with mode `0600`.
- The default service environment filters out `LEAD_SOCKET` and variable names
  that look like they carry credentials.  Privileged services should still be
  given an explicit environment.
- Log files are created with mode `0600`, opened with `O_NOFOLLOW`, and only
  when they are regular files owned by the current user.
- The crash handler sets a restrictive umask before dumping core so that a
  core file is not readable by other users.
- CI runs ShellCheck, a Scheme reader syntax check, and a secret scan.  The
  disclosure process lives in `SECURITY.md`.

### Non-negotiables

- No `eval`, no shell interpolation, no remote code execution from content.
- No root in the UI or the hub. The bridge runs as the user.
- Secrets never in config files committed to git. Use libsecret, age, or environment
  injection from a secret manager.
- Signed packages and updates. Unsigned artifacts do not ship.
- Security fixes get a CVE process and a disclosure policy before public hosting.

---

## 10. Performance and scale targets

| Metric | Target (MVP) | Target (server) |
|---|---|---|
| Shell UI response | < 50 ms | N/A |
| News sync latency | < 30 s for 10 feeds | < 5 s p95 for 10k items/day |
| Hub memory | < 150 MiB | < 1 GiB per node |
| SQLite DB size | < 1 GiB for 1 year | N/A |
| Service status poll | 2 s | Event-driven |
| Federation fan-out | N/A | 100 peers, backpressure + queue |
| Cold start | < 2 s | < 10 s |

If the shell extension ever allocates more than a few megabytes or makes a synchronous
call, the design is wrong. Fix it before adding features.

---

## 11. Observability and failure modes

- Structured logs (JSON) with correlation IDs per connector run.
- Metrics: connector success/failure, ingest rate, queue depth, delivery failures,
  D-Bus call latency.
- Health endpoints: `/healthz` (process alive), `/readyz` (DB reachable, migrations done).
- Lead logs remain the source of truth for process lifecycle.

| Failure | Behavior |
|---|---|
| `psd-hubd` down | Extension shows stale data + "hub offline"; Lead respawns it |
| Lead down | Bridge serves last cached status; extension marks it stale |
| DB locked | WAL mode, short transactions, retry with jitter |
| Feed unreachable | Exponential backoff per connector; other connectors continue |
| D-Bus unavailable | Extension disables itself with a clear menu message |
| Disk full | Log rotation, cap DB growth, stop ingest before corrupting data |
| Bad migration | Fail closed, keep backup, do not start half-migrated |

---

## 12. Decisions (ADRs)

| ID | Decision | Rationale |
|---|---|---|
| ADR-0001 | Lead stays a supervisor | Failure isolation; keeps upstream diffs small |
| ADR-0002 | D-Bus bridge, not direct socket access from the shell | Stable interface, sandboxing, language freedom |
| ADR-0003 | SQLite first, PostgreSQL for servers | Zero-ops for laptops, real concurrency for shared nodes |
| ADR-0004 | ActivityPub for federation | Existing ecosystem, Mastodon-compatible reach |
| ADR-0005 | JSON at boundaries | Evolvable schemas; avoids D-Bus type churn |
| ADR-0006 | Monorepo first | Solo-maintainer sanity; split later if needed |
| ADR-0007 | Debian: coexist with systemd; Guix: Lead as PID 1 | Avoid a doomed systemd replacement on Debian |
| ADR-0008 | Python for the hub MVP | Library coverage and speed of delivery |

Open questions:

- Do we need a dedicated event socket in Lead, or is polling enough for v1?
- Where does the notification policy live: hub config, D-Bus, or a small rules file?
- Do we support E2E-encrypted Matrix rooms in the first communication milestone?
- How much federation moderation is required before opening public registration?

---

## 13. Branding and licensing

- This fork is **unofficial**. Say so in the README, the package description, and the
  About box.
- The product name is **PSD Lead**. Do not present modified builds as the official
  upstream project. Attribution is "based on GNU dmd."
- Keep `COPYING`, copyright headers, and `AUTHORS`. Add your own copyright line to files
  you modify and describe changes in commit messages.
- Upstream-derived code is GPL-3.0-or-later. New PSD-authored code is AGPL-3.0-or-later.
  The combined distribution follows both licenses; see `LICENSE_POLICY.md`.
- Network services that users interact with remotely must satisfy AGPL-3.0 §13 and
  publish a corresponding-source offer.

---

## 14. What "done" looks like for v1

A user boots a PSD system, logs into GNOME, and sees:

- A panel indicator with service health and unread news.
- A menu that shows the top items and lets them open, mark read, or mute.
- A hub that ingests RSS and package/CVE news, stores it locally, and survives restarts.
- Lead restarting the hub when it dies and showing that state in the UI.
- No root daemon in the UI path. No unsigned update. No shell freeze.

That is the vertical slice. Everything else is expansion, not a prerequisite.
