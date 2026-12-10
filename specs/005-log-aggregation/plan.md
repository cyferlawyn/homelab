# Plan 005: Centralized log aggregation
Spec: ./spec.md   ·   Research: ./research.md (VictoriaLogs accepted, binding; collector chosen by spike)   ·   Issue: #41   ·   ADR: [0005](../../docs/adr/0005-logs-victorialogs.md)

## Architecture overview
**VictoriaLogs** (`victorialogs`) is the single store, query API and UI. A collector (`logcollector`, **Grafana Alloy** as planned choice, see spike) discovers every running container through the Docker API, tails its logs, labels each line with the Compose service and container name, and pushes to VictoriaLogs. The same collector reads the host's systemd journal (Docker daemon, kernel, system) read-only and tags it as host. Humans and smoke checks reach the store only through the spec 003 ingress at `https://logs.lab.internal` (certificate from step-ca, research decision 3), with HTTP Basic Auth enforced by VictoriaLogs itself.

```mermaid
flowchart LR
  subgraph Git["git (versioned)"]
    CFG[infra/logs/config.alloy<br/>compose.yaml, ingress.caddy]
  end
  subgraph Host["lab host"]
    DS[(docker.sock<br/>read-only mount)]
    JR[(/var/log/journal, /run/log/journal<br/>read-only mounts)]
    SVC[all Compose services<br/>json-file driver, rotated]
  end
  subgraph Logs["lab-logs (internal)"]
    AL[logcollector<br/>Alloy + positions volume]
    VL[victorialogs<br/>retention + size cap<br/>Basic Auth from Docker secret]
  end
  CFG --> AL
  SVC -.->|stdout/stderr| DS
  DS --> AL
  JR --> AL
  AL -->|push, Basic Auth, internal hop| VL
  subgraph Backend["lab-backend (internal, spec 003)"]
    ING[ingress Caddy :443]
  end
  VL --- ING
  OP[LAN operator / smoke client] -->|DNS logs.lab.internal, HTTPS + Basic Auth| ING
  ING -->|ACME http-01| CA[step-ca]
```

Reuses, does not duplicate: the spec 003 ingress (TLS, route file `infra/logs/ingress.caddy`, `lab_tls` snippet, `lab-backend`), the spec 002 records file (`logs.lab.internal`), the lab root `pki/certs/root_ca.crt` for `curl --cacert`, the json-file log driver config already on every service, the `scripts/ci/*` hooks and the render/docs-check/compose-check script pattern. No new CA, ACME client or reverse proxy.

### What is collected and how (FR-2, FR-3, FR-4, FR-5)
- **Containers:** the collector lists containers through the Docker API and follows new, recreated and restarted ones automatically, with no per-service config. It reads logs through the Docker API, so the existing per-container `json-file` driver (10m x 3) is used **unchanged**: **no existing service's logging config changes** (FR-3). Excluding a service: label `logs.exclude=true` on it (documented). Adding one needs nothing.
- **Fields:** `service` (from `com.docker.compose.service`), `container` (name), `stream` (stdout/stderr), `source=container`, plus VictoriaLogs' `_time` and `_msg`. Stream fields: `source,service,container`.
- **Host:** journal entries get `source=host`, `service=<systemd unit>`, `priority`; scope is kernel plus system units including `docker.service` (spec decision; auth logs and other files are out of scope).
- **Self-collection (NFR-4):** collector and store are ordinary Compose services, collected by the same mechanism and still readable via `docker logs`.

### Collector spike (research decision 1; task T1)
The research could not confirm the collector behaviour. T1 proves it in a throw-away stack before anything else starts and records the outcome in `specs/005-log-aggregation/research-notes.md`.

| Candidate | Pass criteria (all must hold) |
|-----------|-------------------------------|
| **A. Alloy** (`discovery.docker` + `loki.source.docker` + `loki.source.journal` → `loki.write` to VictoriaLogs `/insert/loki/api/v1/push`) | Compose `service` label usable; a recreated container (new ID) is tailed from its first line; collector restart resumes from the positions data without loss (AC-9); journal source works in the stock image with read-only mounts; healthcheck possible (`/-/ready`) |
| **B. Vector** (`file` source on `/var/lib/docker/containers/*/*-json.log` with checkpoints + `journald` source) | Same, plus the Compose service name derivable without the socket (the json files carry only the container ID, so likely fails) |
| **Fallback C. Loki + Alloy + Grafana** | Only if A and B both fail AC-8/AC-9 (research "What would change this decision"). Goes back as a plan-amendment PR, not silently. |

The spike also settles: VictoriaLogs accepts `-retention.maxDiskSpaceUsageBytes=1GiB` (syntax, lowest value); `/health` stays reachable for the healthcheck with `-httpAuth.*` on; `-httpAuth.password=file://…` reads a Docker secret; smallest `-retentionPeriod` and how entries older than it are treated (for AC-6).

Alloy is planned because research scored it best on ingestion fit and the human accepted a read-only socket if only that option meets AC-9. The rest of the plan is written for A; if B wins, only the image, config and mounts of `logcollector` change (the socket mount goes away, a plus for NFR-2).

## Services & images (pinned versions)
| Service | Image | Notes |
|---------|-------|-------|
| `victorialogs` | `victoriametrics/victoria-logs:v1.55.0@sha256:7bec543b83cbff641e4b568c6f28d8e9cd779e4eab3add9f8806c32af23ea1e1` | Open-source tag, **not** `-enterprise`. Version and digest from research (Docker Hub, accessed 2026-12-09). |
| `logcollector` (planned) | `grafana/alloy:v1.22.1@sha256:74a1164f67d9ca7aa08e2d83cbe757bfcc1347376f89b90ac41ab1b668881ee9` | Multi-arch index digest from the Docker Hub tags API, accessed 2026-12-10. Research listed v1.22.0; v1.22.1 is the newer patch tag. Stock (non-distroless) image so a shell exists for the healthcheck. |
| spike alternative `vector` | `timberio/vector:0.59.0-alpine@sha256:0e36bc2a290039e9b6a5e92f04bd2f133223506f72d09682c1df16c015172b7a` | Only if A fails in T1 (Docker Hub, accessed 2026-12-10). A `latest-alpine` image was published later (2026-11-30), so T1 re-checks for a newer exact tag before relying on it. Not committed if A wins. |
| test client (CI only) | `curlimages/curl`, digest already pinned in `scripts/ingress-smoke.sh` | For `curl --cacert`; not a compose service. |
| marker emitter (test only) | existing BusyBox pin from `infra/coredns/Dockerfile` | `infra/logs/compose.test.yaml`, started only by the smoke script: the "sample service" that prints a unique line. |

Defaults for all services: `restart: unless-stopped`, json-file log driver (10m x 3), `no-new-privileges`, `cap_drop: [ALL]`, `read_only: true` with tmpfs, `pids_limit`, `mem_limit` (store 512m, collector 256m as initial values, tuned in T6 from measurements, NFR-5), never `privileged`. Target recorded in the README after T6: idle under ~150 MB RSS for the pair (to be confirmed by measurement).

## Networks, ports, DNS names
| Network | Kind | Members | Purpose |
|---------|------|---------|---------|
| `lab-logs` (new) | **internal**, subnet `${LOGS_NET_SUBNET:-172.31.55.0/24}` | `victorialogs`, `logcollector` | Ingestion path, no egress |
| `lab-backend` (spec 003, internal) | | `victorialogs` | The ingress reaches the store here |

- **No host ports published.** The only LAN entry is the ingress on 443.
- DNS: `logs.lab.internal` is added to `infra/coredns/records.txt`. Route file `infra/logs/ingress.caddy`: `logs.lab.internal { import lab_tls; reverse_proxy victorialogs:9428 }`; the render script derives the http-01 alias, and the ingress Caddyfile does not change (spec 003 AC-7).
- **Non-TLS hops (deviation noted for review, FR-9):** (1) ingress → store on `lab-backend`, (2) collector → store on `lab-logs`. Both are internal Docker networks with no egress, carry Basic Auth, and follow the plaintext-hop pattern accepted in specs 003/004. VictoriaLogs' mTLS/autocert is Enterprise-only and not used. If the owner wants TLS on hop (2), the collector could push to `https://logs.lab.internal` via the ingress; not chosen, because it makes the log path depend on the ingress.

## Volumes & persistence
- `victorialogs-data` (`/victoria-logs-data`): the store; survives `down`/`up`.
- `logcollector-data` (Alloy data dir): positions/WAL so a collector restart resumes where it stopped (AC-9).
- Read-only bind mounts into `logcollector` (none writable): `/var/run/docker.sock` (Docker API for discovery and log reads), `/var/log/journal` and `/run/log/journal` (host journal), `/etc/machine-id` (journal reader), `infra/logs/config.alloy`.
- **Disk bound (FR-7, AC-7):** `LOGS_MAX_DISK` (default `1GiB`, owner decision) → `-retention.maxDiskSpaceUsageBytes`, plus the time limit below. The README states the upper bound (cap plus headroom for in-flight partitions, measured in T6) and how to compute it. Docker's own json-file logs add at most 30 MB per container (existing).

## Secrets & config
- **Retention (FR-7):** `LOGS_RETENTION` in `.env` (default `7d`) → `-retentionPeriod`; the size cap `LOGS_MAX_DISK` is its companion. They are documented together as "the retention setting"; the time value is the one operators normally change.
- **Credential (FR-10):** Docker secret `logs_password` from git-ignored `infra/logs/secrets/logs_password`; user name `LOGS_USER` (default `lab`). Committed: `infra/logs/secrets/logs_password.example` and `.env.example` entries (`LOGS_USER`, `LOGS_RETENTION`, `LOGS_MAX_DISK`, `LOGS_NET_SUBNET`, `DOCKER_GID`). `scripts/logs-bootstrap.sh` generates a random password if absent (documented bootstrap; the CI bootstrap hook calls it) and checks `DOCKER_GID` (group of the socket, so the unprivileged collector can read it).
- VictoriaLogs flags: `-httpAuth.username=${LOGS_USER}`, `-httpAuth.password=file:///run/secrets/logs_password`; Alloy pushes with `basic_auth { password_file = "/run/secrets/logs_password" }`. SSO later: drop the flags and have the ingress `forward_auth` (spec 003) enforce identity; the store is unchanged.
- All collector config is `infra/logs/config.alloy` (FR-11). The built-in VictoriaLogs UI is the view, so nothing needs UI provisioning (AC-13).

## Security considerations
- **Docker socket (NFR-2; owner-approved if needed):** a `:ro` socket mount still grants the full Docker API, so it is root-equivalent on the host. Mitigations: only `logcollector` has it; the container sits on an internal network (no egress, no published ports); read-only rootfs, all caps dropped, non-root with `group_add: [${DOCKER_GID}]`, pinned image, config from git read-only. Rejected: a socket proxy (one more image; its filtering of `/containers/*/logs` would need verifying) and the Docker `journald`/`gelf` drivers (change every service, FR-3). If spike B passes the socket is dropped.
- **Journal mounts** are read-only; they expose host logs, which is the purpose (FR-4) and why access is authenticated.
- **Access (FR-10, NFR-1):** unauthenticated requests get 401 from VictoriaLogs; only 443 is on the LAN, with TLS from the ingress; no `-k` anywhere (grep check, AC-10). The password is a Docker secret, never an env var or in git. A shared credential is accepted by the owner.
- Log content may contain secrets: retention is bounded, nothing leaves the LAN, no external sinks are configured.
- Advisories arrive via image bumps; Dependabot already watches Docker files.

## Observability (metrics, logs, healthchecks)
- Healthchecks: `victorialogs` via its built-in healthcheck flag or `wget -q -O /dev/null http://127.0.0.1:9428/health` (exact form decided in T1; must work with Basic Auth on); `logcollector` via `http://127.0.0.1:12345/-/ready`. `start_period` 15s; state visible in `docker compose ps` (NFR-4).
- Both expose Prometheus `/metrics` on the internal network; spec 004 can add a `monitoring.yml` scrape file later (not part of this spec, no alert rules here).
- Both components' logs are collected by the collector itself and remain readable via the json-file driver.

## Test / validation strategy (maps to ACs)
Checks live in `scripts/logs-smoke.sh` (called from `scripts/ci/smoke.sh`), `scripts/logs-compose-check.sh`, `scripts/logs-docs-check.sh` and `scripts/logs-test-retention.sh` (nightly hook). The marker service in `infra/logs/compose.test.yaml` is started by the smoke script only. Queries run from a throw-away client on `lab-dns` (as in spec 003) with `curl --cacert pki/certs/root_ca.crt -u <user>:<secret>` against `https://logs.lab.internal`. API: `POST /select/logsql/query` with `query`, `start`, `end`.

| AC | Validation |
|----|------------|
| AC-1 | `docker compose up -d --wait`; `docker inspect -f '{{.State.Health.Status}}'` is `healthy` for `victorialogs` and `logcollector`. |
| AC-2 | Emitter prints `MARK-<uuid>`; the smoke script polls the query API up to 60 s and fails on timeout. |
| AC-3 | Query by `service:logmark` plus the marker returns it; a query on another service (`service:hello`) does not return it; a `start`/`end` window ending before the marker's `_time` returns nothing. |
| AC-4 | Queries `service:step-ca` (or `pki-sample`) and `service:logmark` both return lines from the same store. |
| AC-5 | CI: `logger -t logs-smoke MARK-HOST-<uuid>` on the runner, then query `source:host` plus the marker; result carries `source=host`, the container marker `source=container`. If the runner has no readable journal for the container, the check is skipped with a visible notice and the README's manual check (same commands) applies; this is then listed under Not verified in the implementing PR. |
| AC-6 | README names `LOGS_RETENTION` and the compose config shows it (docs/compose check). `scripts/logs-test-retention.sh` (nightly) starts a store with the shortest retention T1 proves, pushes an entry older than that and a fresh one, and asserts the old one is not returned. CI cannot wait days, so this proves enforcement of the setting; the exact mechanism (ingest drop vs background deletion) is recorded in T1 and the README. |
| AC-7 | `logs-compose-check.sh` asserts `-retentionPeriod` and `-retention.maxDiskSpaceUsageBytes` in the resolved config; `logs-docs-check.sh` asserts the *Disk usage* heading and a stated bound. |
| AC-8 | `docker compose up -d --force-recreate logmark` (new container ID); a new `MARK-<uuid2>` is found and the earlier marker is still queryable. |
| AC-9 | (a) `docker stop logcollector`, emitter prints a marker, `docker start logcollector`, marker found; (b) the same with `victorialogs`. Markers stay far inside the json-file rotation window. |
| AC-10 | Client: `curl --cacert root_ca.crt -u … https://logs.lab.internal/select/vmui/` succeeds, the same without `--cacert` fails verification; a grep over `infra/logs`, `scripts` and READMEs for `-k`/`--insecure`/`--no-check-certificate` finds nothing. |
| AC-11 | Requests to the query API and UI without credentials return 401; with the secret-supplied credentials return 200. |
| AC-12 | `logs-compose-check.sh` over `docker compose config --format json` for `victorialogs`, `logcollector`: healthcheck, `restart`, `logging.driver`, image pinned by tag and digest, no `latest`, not privileged; `gitleaks` in CI; `git ls-files` shows credentials only as `*.example`. |
| AC-13 | On fresh logs volumes (`docker compose down -v`, then bootstrap and up) the UI path and the AC-2 query work with no manual step. |
| AC-14 | `logs-docs-check.sh`: README headings *What is collected*, *Searching and filtering*, *Retention*, *Disk usage*, *Add or exclude a service*, *Host logs*, *Troubleshooting*. |
| AC-15 | A client using only the lab DNS resolves `logs.lab.internal` to `LAB_HOST_IPV4`; queries work from a client network with no internet (internal network, as in spec 003 AC-10). The manual check from a real LAN device is documented in the README. |

## Alternatives considered & decisions (→ ADR 0005)
- **VictoriaLogs vs Loki/Graylog/OpenObserve:** decided in research (4.30 vs 3.60/2.45/3.00), binding, not reopened.
- **Alloy vs Vector as collector:** Alloy planned, decided by the T1 spike; the Loki stack is the documented fallback.
- **TLS:** through the spec 003 ingress (owner decision), not an ACME sidecar and not Enterprise autocert.
- **Auth:** VictoriaLogs' own Basic Auth (secret file) rather than ingress `basic_auth`, so the UI and the collector path use one mechanism and the ingress route stays a plain proxy.
- **Docker log drivers (journald/gelf/syslog) as transport:** rejected, changes every service.
- **Docker socket proxy:** rejected for now.

## Risks
- **Collector gap** (the research's main risk): recreation handling, positions resume and journal support in the container are unverified; T1 spike with a defined fallback.
- **Docker socket** is root-equivalent; mitigated and owner-accepted; removed if Vector passes.
- **Runner journal:** CI runners may not expose a readable journal to a container; AC-5 may degrade to a documented manual check.
- **AC-6 realism:** retention cannot be observed over real days in CI; the check proves enforcement with the shortest accepted retention.
- **Low size cap:** `-retention.maxDiskSpaceUsageBytes` at 1 GiB is unverified; if rejected, the lowest accepted value is used and the spec's 1 GB decision goes back as a deviation PR.
- **Small project** (~2.6k stars): digest pinned; exit via standard ingest formats.
- **Ordering:** depends on specs 002 and 003 being implemented first (spec decision); `logs.lab.internal`, `lab_tls` and `lab-backend` come from them.
- **Resource use:** 7 days and 1 GiB are initial values; the owner revisits them once the full stack runs (spec decision).
