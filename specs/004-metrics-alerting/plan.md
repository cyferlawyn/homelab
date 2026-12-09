# Plan 004: Metrics collection and alerting for the lab
Spec: ./spec.md   ·   Research: ./research.md (Prometheus + Alertmanager + Mailpit accepted, binding)   ·   Issue: #40   ·   ADR: [0004](../../docs/adr/0004-metrics-prometheus-alertmanager.md)

## Architecture overview
Prometheus scrapes exporters and probes endpoints, evaluates rules and sends alerts to Alertmanager, which mails them to **Mailpit**, the lab's own local receiver (and test sink). Nothing leaves the LAN and every network the stack uses is `internal: true`.

- **Collection:** `node-exporter` (host), `telegraf` (containers, Docker input, Prometheus output), `blackbox` (HTTPS probes: CA health, certificate expiry, sample service reachability) and the CA/Caddy own metrics endpoints where they exist.
- **Per-service config (FR-9):** each service ships `infra/<service>/monitoring.yml`, a Prometheus *scrape-config file*. `scripts/monitoring-render.sh` collects and validates them into the git-ignored `infra/monitoring/rendered/scrape.d/`, which Prometheus loads through `scrape_config_files` (glob). No central target list and no Docker socket in Prometheus (`docker_sd_configs` rejected). Adding a service = one file + `scripts/monitoring-reload.sh` (SIGHUP, no restart).
- **TLS (FR-10):** none of the chosen tools speaks ACME. Two stock-Caddy fronts reuse the pattern of specs 001/003:
  1. **UIs/APIs for humans** (`prometheus.lab.internal`, `alertmanager.lab.internal`, `mailpit.lab.internal`) are routes of the spec 003 ingress (research decision 3). Route files live in `infra/monitoring/ingress.caddy`; Prometheus publishes no host port.
  2. **Machine endpoints** (scrapes, Prometheus→Alertmanager, Alertmanager→Mailpit API, test-sink API) are served by one `mon-tls` Caddy that obtains per-name ACME certificates (`node.mon.lab.internal`, `telegraf.mon…`, `blackbox.mon…`, `alertmanager.mon…`, `mailpit.mon…`) and proxies to the component over the internal `lab-mon` network. Prometheus and Alertmanager verify them with `tls_config.ca_file` = lab root. The plaintext hop `mon-tls`→component stays inside the internal `lab-mon` network and is documented (same accepted pattern as spec 003).
  - Mailpit's SMTP STARTTLS cannot be fronted by Caddy; Mailpit reads the `mailpit.mon.lab.internal` certificate files from the `mon-tls-data` volume (read-only mount). Whether Mailpit accepts these files and picks up renewals is a spike (T1); the fallback is in Risks.
- **Thresholds (FR-6, NFR-8):** rule files are templates (`infra/monitoring/rules/*.rules.yml.tmpl`); the render script fills thresholds and `for:` durations from `.env` (defaults from the spec). Rendered rules are what Prometheus loads and what `promtool` tests.

```mermaid
flowchart LR
  subgraph Git["git (versioned)"]
    RT[infra/monitoring/rules/*.tmpl<br/>prometheus.yml, alertmanager.yml.tmpl, Caddyfile]
    SM[infra/service/monitoring.yml<br/>per-service scrape configs]
    IR[infra/monitoring/ingress.caddy]
  end
  RT & SM --> RS[scripts/monitoring-render.sh<br/>+ .env thresholds]
  RS --> RD[infra/monitoring/rendered/<br/>rules, scrape.d, alertmanager.yml<br/>git-ignored]
  subgraph Mon["lab-mon (internal)"]
    P[prometheus]
    AM[alertmanager]
    MP[mailpit<br/>SMTP + API/UI]
    NE[node-exporter]
    TG[telegraf<br/>Docker input]
    BB[blackbox]
    T[mon-tls<br/>Caddy, ACME client]
  end
  RD --> P & AM
  P -->|HTTPS, ca_file=lab root| T
  T --> NE & TG & BB & AM & MP
  AM -->|SMTP STARTTLS, lab root| MP
  BB -->|probe https, lab root| PKI[lab-pki: step-ca, ingress aliases, pki-sample]
  P -->|scrape step-ca / Caddy metrics| PKI
  T -->|ACME http-01| CA[step-ca]
  ING[spec 003 ingress<br/>prometheus / alertmanager / mailpit .lab.internal] -->|plain HTTP, lab-backend| P & AM & MP
  OP[LAN operator] -->|HTTPS 443| ING
```

Reuses, does not duplicate: `lab-pki` (CA, root cert `pki/certs/root_ca.crt`), the spec 003 ingress and `lab-backend`, the Caddy pin (specs 001/003), the render-script and `scripts/ci/*` hook patterns of specs 002/003, `.env.example`.

**Dependencies:** spec 001 (CA), spec 002 (DNS, implemented first per the spec's clarification) and **spec 003 (ingress, implemented first per research decision 3)**. Tasks are ordered after both.

## Services & images (pinned versions)
Versions are the latest releases looked up in research on 2026-12-09 (GitHub releases API). **Digests could not be resolved while planning** (this agent had no registry access); task T1 resolves and writes `tag@sha256` for every image, and `monitoring-compose-check.sh` fails on any image without a digest. The repository names for Alertmanager and node-exporter were not verified in research either (`quay.io/prometheus/…` follows the project's convention); T1 confirms every name resolves.

| Service | Image (tag; digest set in T1) | Purpose |
|---------|-------------------------------|---------|
| `prometheus` | `quay.io/prometheus/prometheus:v3.16.0` | TSDB, scrapes, rules; `promtool` for CI |
| `alertmanager` | `quay.io/prometheus/alertmanager:v0.35.1` | Routing/dedup; `amtool` for CI |
| `node-exporter` | `quay.io/prometheus/node-exporter:v1.13.1` | Host CPU/memory/disk/network |
| `telegraf` | `telegraf:1.40.4-alpine` (T1 measured digest `sha256:cf86d98a43dc341ef551f0ed9e7d0e77363ef8be1de2fb6de4fb4103fb415da1` on `telegraf:alpine`; T5 confirms it equals the `1.40.4-alpine` tag, else re-resolves) | Per-container metrics via `[[inputs.docker]]` + `[[outputs.prometheus_client]]` (research decision 4) |
| `blackbox` | `quay.io/prometheus/blackbox-exporter:v0.30.0` | HTTPS probes, `probe_ssl_earliest_cert_expiry` |
| `mailpit` | `axllent/mailpit:v1.34.1` | Local SMTP receiver, UI, REST API (test sink) |
| `mon-tls` | `caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0` | ACME client + TLS front for machine endpoints (same pin as 001/003) |

Defaults for all: `restart: unless-stopped`, json-file log driver (10m × 3), `mem_limit` (Prometheus 1g, others 128–256m), `pids_limit`, `no-new-privileges`, `cap_drop: [ALL]`, `read_only: true` with tmpfs where needed, healthchecks (below). No service is `privileged`.

## Networks, ports, DNS names
| Network | Kind | Members |
|---------|------|---------|
| `lab-mon` (new) | **internal**, subnet `${MON_NET_SUBNET:-172.31.54.0/24}` | all monitoring services |
| `lab-pki` (existing, internal) | | `mon-tls` (aliases for http-01 on the `*.mon.lab.internal` names), `prometheus` and `blackbox` (scrape/probe the CA, ingress aliases, `pki-sample`) |
| `lab-backend` (spec 003, internal) | | `prometheus`, `alertmanager`, `mailpit` (so the ingress can reach the UIs) |

- **No host ports are published by monitoring.** Humans reach the three UIs through the ingress on 443.
- LAN names (records added to `infra/coredns/records.txt`): `prometheus.lab.internal`, `alertmanager.lab.internal`, `mailpit.lab.internal`. T1 found that the `*.mon.lab.internal` names are not in `records.txt`; T2/T4 add every `*.mon.lab.internal` name used (aliases on `lab-mon`/`lab-pki`) so they resolve where the lab DNS applies.
- Internal machine names `*.mon.lab.internal` are Docker aliases on `lab-mon`/`lab-pki`, as `ca.lab.internal` is in spec 001. **Deviation noted for review:** FR-10 says names resolve via the lab DNS; for container-to-container endpoints Docker DNS is used because the lab DNS is not attached to internal networks (spec 002 design). LAN-facing names do use the lab DNS.
- `node-exporter` needs the host network namespace for real host network metrics. Design to test in T1: `network_mode: host`, listening on the `lab-mon` bridge gateway address only (`172.31.54.1:9100`, never a LAN address), fronted by `mon-tls` via that address. If an internal network does not expose a host-side gateway address, the fallback is bridge mode with `/proc` and `/sys` mounted read-only, which loses host NIC metrics; that is a spec deviation (FR-2) and goes back as a spec PR, not silently.

## Volumes & persistence
- `prometheus-data` (`/prometheus`): TSDB, survives `down`/`up` (NFR-9, AC-14).
- `alertmanager-data`: silences and notification log.
- `mailpit-data`: message DB, bounded by `MP_MAX_MESSAGES` (default 500; verified in T1). Because Mailpit exits under `read_only: true` (it opens a DB in `/tmp`), `mailpit` gets `tmpfs: /tmp` (or a writable `--database` path on `mailpit-data`), and `--allowed-hosts` is set to the ingress names.
- `mon-tls-data`: ACME account and certificates; mounted read-only into `mailpit` for its SMTP certificate.
- Read-only bind mounts: `infra/monitoring/rendered/` (rules, `scrape.d`, `alertmanager.yml`), `infra/monitoring/prometheus.yml`, `Caddyfile`, `blackbox.yml`, and the lab root `pki/certs/root_ca.crt` at `/pki/root_ca.crt`.
- Host mounts, all read-only and documented with their reason: `node-exporter`: `/` at `/host` (`--path.rootfs=/host`, per-filesystem disk space); `telegraf` has **no host mounts**; its only mount is the Docker socket, read-only (see Security), plus the read-only `infra/monitoring/telegraf.conf`. It runs non-root (`user: 100:101`, `group_add` the Docker socket's group id, which is host specific and read from `.env`/bootstrap in T5), `read_only`, `cap_drop: [ALL]` (the default entrypoint fails with `cap_drop: ALL`; setting `user` skips it).

**Retention and size (FR-5, AC-7, AC-8):** the single operator knob is **`METRICS_RETENTION_DAYS`** (default `15`), passed as `--storage.tsdb.retention.time=${METRICS_RETENTION_DAYS:-15}d`. A fixed hard ceiling `--storage.tsdb.retention.size=10GB` is written in the compose file as a safety limit (not a knob; changing it means editing the file, documented). Whichever hits first applies, so the README states "at most about 10 GB for the TSDB" (the WAL counts toward the size per the Prometheus docs). Mailpit adds a few MB; container logs are capped at 30 MB each. Verified through `/api/v1/status/flags`.

## Secrets & config
- **No secrets by default:** Mailpit accepts SMTP on the internal network and no external credentials exist (FR-13). If an operator later adds an authenticated channel, the password goes in a Docker secret file `secrets/alert_smtp_password` (git-ignored) with `secrets/alert_smtp_password.example` committed; not wired by default.
- `.env.example` gains (defaults from the spec, NFR-8): `METRICS_RETENTION_DAYS=15`, `MON_DOWN_FOR=2m`, `MON_CERT_WARN_DAYS=10`, `MON_CERT_CRIT_DAYS=3`, `MON_DISK_USED_RATIO=0.85`, `MON_DISK_PREDICT_HOURS=24`, `MON_EVAL_INTERVAL=15s`, `MON_NET_SUBNET=172.31.54.0/24`, `ALERT_EMAIL_FROM`, `ALERT_EMAIL_TO` (placeholders such as `alertmanager@lab.internal`).
- Rendered, git-ignored: `infra/monitoring/rendered/` (added to `.gitignore`).
- Per-service scrape file shape (the render script rejects `insecure_skip_verify` and non-`ca_file` TLS):
  ```yaml
  scrape_configs:
    - job_name: hello
      scheme: https
      tls_config: { ca_file: /pki/root_ca.crt }
      static_configs: [{ targets: ["hello.lab.internal:443"] }]
  ```
  Certificate-expiry coverage uses the same mechanism: a probe job `tls-<name>` through blackbox with the target URL set in that service's file.
- Rules (templates, rendered): `service-down` (`up == 0` or `probe_success == 0` for `MON_DOWN_FOR`; a container rule `ContainerDown` fires when a Compose service has **no** `docker_container_status_uptime_ns{com_docker_compose_service="X"}` series with `container_status="running"` for `MON_DOWN_FOR`, i.e. it keys on the absence of the `running` series per service, never on the presence of an `exited` one, because Telegraf's stale `exited` series lingers for `expiration_interval` (60 s) after a restart; exact expression and label names are confirmed in T5), `cert-expiry` (warning at `MON_CERT_WARN_DAYS`, critical at `MON_CERT_CRIT_DAYS`, from `probe_ssl_earliest_cert_expiry - time()`), `disk-filling` (used ratio above threshold, or `predict_linear` over 6 h hitting zero within `MON_DISK_PREDICT_HOURS`), `monitoring-self` (any monitoring component `up == 0`, `alertmanager_notifications_failed_total` increasing, a `Watchdog` always-firing heartbeat). Alertmanager sends everything to one `mailpit` email receiver with `require_tls: true` and `tls_config.ca_file` = lab root.
- CA metrics (FR-4, AC-3): T1 found that step-ca already serves metrics (`"metricsAddress": ":9100"` in `ca.json.tmpl`, spec 001), so no `ca.json.tmpl` change is needed; Prometheus scrapes `step-ca:9100` on `lab-pki` (plaintext, internal, listed among the documented plaintext hops). The blackbox probe of `https://ca.lab.internal:9000/health` still provides `probe_success{job="ca"}` and the CA certificate expiry. Caddy's `metrics` listener from spec 003 is scraped if present.

## Security considerations
- LAN-only: no published ports; UIs only through the ingress; every attached network is `internal`. Prometheus runs without `--web.enable-lifecycle` and `--web.enable-admin-api` (reload is SIGHUP); remote read/write are unused (relevant to the advisories in research).
- **Unauthenticated access (FR-12):** the UIs are open to anyone on the LAN who can reach the ingress. Accepted for a LAN-only lab; recorded in the ADR and README; centralised authentication is a later capability.
- TLS: scrapes, Prometheus→Alertmanager and Alertmanager→Mailpit verify against the lab root. No `-k`/`insecure_skip_verify`/`--insecure` anywhere; `scripts/monitoring-check-tls.sh` greps configs and scripts (AC-11). The only plaintext hops are `mon-tls`/ingress → component inside internal networks, listed in the README.
- **Documented exceptions to NFR-3 (AC-17 allows them):** (a) `telegraf` mounts the Docker socket **read-only** because per-Compose-service metrics and labels come from the Docker API (T1 measured that no socket-less source gives them). A read-only bind mount does **not** restrict the API: the socket is root-equivalent on the host, so this is accepted only because `telegraf` is non-root, `read_only`, `cap_drop: ALL`, reachable only on internal `lab-mon`, `mon-tls` proxies **only `/metrics`**, and it is not an externally reachable service. A socket proxy limited to read-only container queries would reduce the exposure; it is untested and listed as a possible follow-up, not part of this plan; (b) `node-exporter` uses the host network namespace and a read-only `/` mount (reason above; measured working in T1). Nothing is privileged; research decision 2 (privilege exception) is not needed.
- **node-exporter exposure (FR-12):** it listens on `172.31.54.1:9100` (the `lab-mon` gateway). T1 measured it reachable from containers on the default bridge and from `lab-mon`, but **not** from the internal `lab-pki` / `lab-backend`. "LAN-only" therefore means "not reachable from outside the host"; other non-internal containers on the same host can reach it. Documented in the README and ADR; no FR-2 change.
- Containers run read-only with all capabilities dropped.
- Image advisories: pinned digests plus Dependabot (already covering Docker files) for bumps.

## Observability (metrics, logs, healthchecks)
Healthchecks (interval 15 s, `start_period` as needed):
- `prometheus`: `wget -q -O /dev/null http://127.0.0.1:9090/-/healthy`; `alertmanager`: `/-/healthy` on 9093; `blackbox`: `/-/healthy`; `node-exporter`/`telegraf`: `/metrics` on localhost (the Telegraf command, e.g. busybox `wget`, is confirmed in T5); `mailpit`: `["CMD", "/mailpit", "readyz"]` (verified in T1; the image has no `wget`/`curl`); `mon-tls`: admin API answers **and** all `*.mon` certificates exist in `/data/caddy/certificates` (same pattern as the ingress).
- Self-monitoring (NFR-6): Prometheus scrapes itself, Alertmanager, `mon-tls` and the exporters (Mailpit via probe if it has no metrics); rules `MonitoringComponentDown` and `AlertDeliveryFailing` plus the `Watchdog` heartbeat (visible as a periodic mail in Mailpit; external dead-man switches are out of scope).
- Logs: json-file driver, readable with `docker compose logs <service>`; spec 005 will collect them.

## Test / validation strategy (maps to ACs)
Checks live in `scripts/monitoring-smoke.sh` (called from `scripts/ci/smoke.sh`), `scripts/monitoring-compose-check.sh` and `scripts/monitoring-check-tls.sh` (static), `scripts/monitoring-docs-check.sh`, `scripts/monitoring-test-alerts.sh` (end-to-end alert tests with shortened timings), and `infra/monitoring/tests/*.test.yml` (promtool unit tests). `scripts/ci/bootstrap.sh` writes monitoring defaults into the CI `.env` and runs `monitoring-render.sh`. Clients are throw-away containers with the root mounted read-only (the pinned curl image chosen in plan 003 T6).

| AC | Validation |
|----|------------|
| AC-1 | `docker compose up -d --wait`, then `docker inspect -f '{{.State.Health.Status}}'` = `healthy` for all seven services. |
| AC-2 | `curl --cacert root_ca.crt https://prometheus.lab.internal/api/v1/query?...` (via the ingress, through lab DNS); queries `node_memory_MemAvailable_bytes` and `docker_container_cpu_usage_percent{com_docker_compose_service="prometheus"}` (label name as exposed by Telegraf, confirmed in T5) each return ≥ 1 sample. No `-k`. |
| AC-3 | A CA metric returns data (`probe_success{job="ca"}` or the step-ca metric chosen in T1); `probe_ssl_earliest_cert_expiry` exists for `ca.lab.internal` and `hello.lab.internal` (spec 003 sample), plus `sample.lab.internal` (`pki-sample`). |
| AC-4 | `monitoring-test-alerts.sh cert`: re-render with `MON_CERT_WARN_DAYS=40` (above the 30 d leaf lifetime), SIGHUP, wait for `CertificateExpiringSoon` firing in Prometheus, then assert the mail in Mailpit (`/api/v1/search`) names the alert. Restores real thresholds afterwards. |
| AC-5 | `monitoring-test-alerts.sh down`: re-render with `MON_DOWN_FOR=30s`, `docker compose stop hello`, assert firing within 30 s + one evaluation interval, mail received, `docker compose start hello`, assert the resolved mail. |
| AC-6 | `promtool test rules infra/monitoring/tests/disk.test.yml` with synthetic series (ratio above threshold; falling free space for the prediction). Service-down and certificate rules get synthetic tests too. No disk is filled. |
| AC-7 | Smoke reads `/api/v1/status/flags`: `storage.tsdb.retention.time` equals `${METRICS_RETENTION_DAYS}d`; a second run with `METRICS_RETENTION_DAYS=7` shows `7d`. Docs check: README names the variable. |
| AC-8 | `docker compose config` and the flags endpoint show `retention.size=10GB`; README states the maximum. |
| AC-9 | `monitoring-test-alerts.sh discover`: create a temporary `infra/zz-monitoring-test/monitoring.yml`, run `monitoring-reload.sh`, assert the job appears in `/api/v1/targets`, assert `git diff` touches no central list or `infra/monitoring/prometheus.yml`, remove it. |
| AC-10 | `docker network inspect` shows `Internal=true` for every network the monitoring containers join; `docker exec prometheus wget -T3 -q -O- http://example.com` fails; the AC-4/5 tests run in this topology and read the mail from Mailpit's API (local sink). |
| AC-11 | `monitoring-check-tls.sh` greps `infra/monitoring`, `infra/*/monitoring.yml`, `scripts/monitoring-*` for `-k`, `--insecure`, `insecure_skip_verify`, `skip_verify`, `no-check-certificate`; scrapes of the `*.mon` endpoints are `up == 1` with `ca_file` only. |
| AC-12 | `openssl s_client -connect <INGRESS_BIND_ADDR>:443 -servername prometheus.lab.internal -CAfile root_ca.crt -verify_return_error` exits 0 (also `alertmanager.`, `mailpit.`); names resolve via CoreDNS (`nslookup` against `DNS_BIND_ADDR`). Internal `*.mon` certificates are verified by `up == 1` scrapes and a blackbox probe of each. |
| AC-13 | `monitoring-test-alerts.sh self`: stop `node-exporter` (→ `MonitoringComponentDown`), and separately stop `mailpit` (→ `AlertDeliveryFailing`); assert both fire; restore. |
| AC-14 | Note a sample timestamp, `docker compose down && up -d --wait`, range-query the earlier window: samples still present. |
| AC-15 | `docker run --rm` the pinned images: `promtool check config`, `promtool check rules` on rendered rules, `amtool check-config`; `yamllint` on all YAML; Prometheus healthy at startup (AC-1) shows rules load. |
| AC-16 | `gitleaks` in CI; `git ls-files` contains only `.env.example`/`*.example` for secret inputs, nothing from `rendered/`. |
| AC-17 | `monitoring-compose-check.sh` over `docker compose config --format json`: healthcheck, restart, `logging.driver`, image `tag@sha256`, not `latest`, no `privileged`, no Docker socket except the documented read-only `telegraf` exception, no `ports` on monitoring services. |
| AC-18 | `monitoring-docs-check.sh`: README headings *What is collected*, *Add a service*, *Alert rules and thresholds*, *Retention*, *Alert channel*, *Tests*, *Troubleshooting* exist; reviewer follows *Add a service* and *Retention* manually. |

## Alternatives considered & decisions (→ ADR if significant)
- Tool choice (Prometheus vs VictoriaMetrics vs Netdata; Mailpit vs ntfy): decided in research; ADR 0004 records the topology on top.
- **`docker_sd_configs`** rejected (needs the socket in Prometheus); per-service scrape files chosen.
- **UIs via spec 003 ingress** (research decision) while **`mon-tls`** handles machine endpoints, because the ingress backend hop is plaintext and scrape traffic should be TLS-verified.
- **Exporter-native TLS** (`--web.config.file`) rejected: needs certificate files from a sidecar and per-exporter reload; Telegraf's TLS option for the Prometheus output was not evaluated. One Caddy front is uniform.
- **Telegraf Docker input instead of cAdvisor** (human decision on PR #106, 2026-12-09): the default deployment is Docker Desktop on Windows/WSL2, where cAdvisor v0.61.1 only reports the host root and fails to register the Docker factory (needs a containerd socket the VM does not expose). Accepted downsides: not part of the Prometheus ecosystem (`docker_container_*` names, not `container_*`), still root-equivalent via the socket. See research decision 4 and the amendment below.
- **VictoriaMetrics as store** re-checked in T1 and still rejected: OSS build has `-retentionPeriod` only, no size cap (AC-8).
- **Retention as one value:** time knob plus fixed size ceiling instead of two knobs (AC-7 demands exactly one).
- **Templated rules** because `for:` durations cannot be variables.

## Risks
- **Digests and image names:** resolved in T1 (see `research-notes.md`); T4/T5 write them into compose files; compose-check enforces digests.
- **node-exporter host network on an internal bridge gateway:** verified working in T1 on Docker Desktop (WSL2); behaviour on a native Linux host is the same mechanism but was not measured.
- **step-ca metrics endpoint:** verified in T1, already served by spec 001 (`:9100`, plain HTTP on `lab-pki`); no `ca.json.tmpl` change; the plaintext hop is documented.
- **Mailpit SMTP TLS:** verified in T1 (STARTTLS with a lab-CA leaf, `--smtp-require-starttls`), so the `require_tls: false` fallback is not needed. Renewal is **not** picked up (no reload, `SIGHUP` kills it): T4 restarts `mailpit` on certificate renewal.
- **Telegraf specifics unverified:** the Prometheus label names, the healthcheck command, that the digest measured on `telegraf:alpine` equals the `1.40.4-alpine` tag, and the host-specific Docker socket group id. T5 checks each.
- **Container-down rule:** keyed on the absence of the `running` series per service (see rules); T5 verifies it with `docker stop`/`start`. `up`/probe rules cover AC-5 regardless.
- **Dependencies:** needs specs 002 and 003 implemented; a slip blocks implementation, not planning.
- **Unauthenticated UIs on the LAN** (FR-12) until the SSO capability exists.
- **Watchdog is not a true dead-man switch:** if Prometheus and Alertmanager both die, only the missing heartbeat mail reveals it.

## Amendment 2026-12-09 (PR #106): container metrics source is Telegraf
Decided by the human on PR #106 after the T1 spike: the default deployment is Docker Desktop on Windows/WSL2, where cAdvisor is of no help. Changes versus the earlier plan:
- `cadvisor` is replaced by `telegraf` (`[[inputs.docker]]` + `[[outputs.prometheus_client]]`); no host mounts, only the read-only Docker socket; non-root, `read_only`, `cap_drop: ALL`.
- Container metric names are `docker_container_*`, not `container_*`; the AC-2 sample query and the container-down rule changed accordingly.
- The NFR-3 socket exception now names `telegraf`; the spec text (NFR-3, AC-17) already allows documented exceptions and needs no change.
- New T4/T5 requirements from T1: Mailpit `tmpfs: /tmp`, restart on renewal, `--allowed-hosts`, `*.mon.lab.internal` DNS records, node-exporter exposure note.
- Still unverified (T5 checks): Prometheus label names, Telegraf healthcheck, `1.40.4-alpine` digest, socket group id, and a read-only socket proxy as a possible hardening follow-up.
