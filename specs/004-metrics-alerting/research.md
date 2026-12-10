# Research 004: Metrics collection and alerting
Spec: ./spec.md   ·   Date: 2026-12-09   ·   Status: Accepted

All web facts were accessed on **2026-12-09**. `unverified` = not confirmed from a source I could read.

## Context & constraints
- Spec 004 (Approved): host and container metrics (FR-2/3), CA and certificate-expiry metrics (FR-4), bounded retention set by one value (FR-5, AC-7/8), version-controlled alert rules for down / cert expiry / disk (FR-6), a **lab-local alert receiver that doubles as test sink** (FR-7, AC-4/5/10), per-service config for discovery (FR-9), TLS from the lab CA via ACME with no skipped verification (FR-10, NFR-1), no privileged containers and no Docker socket in reachable services (NFR-3), self-monitoring (NFR-6), offline (FR-11). Dashboards are out of scope.
- Stack today ([docs/stack.md](../../docs/stack.md)): step-ca (ACME), step-cli, Caddy 2.11.9 (ACME client / HTTPS), CoreDNS (`lab.internal`), BusyBox. Specs 003 (proxy) and 005 (logs) are specced, not yet chosen. No metrics tool exists; the only reuse is that Caddy and step-ca can expose metrics.
- The choice has two parts: (1) metrics store + rule engine + alert router, (2) the local alert receiver. Exporters are needed under every option.

## Decision criteria
| # | Criterion | Weight | Why it matters here |
|---|-----------|--------|---------------------|
| 1 | Spec coverage (metrics, rules, alert routing, firing list) | 20 | FR-2…FR-8 are the core capability. |
| 2 | Bounded storage / single retention setting | 15 | FR-5, AC-7, AC-8: storage "cannot grow without bound", max disk stated in README. |
| 3 | TLS + lab-CA integration, no insecure options | 15 | FR-10, NFR-1, AC-11/12; constitution "TLS everywhere". |
| 4 | Config-as-code and per-service discovery without the Docker socket | 15 | FR-9, NFR-3, NFR-7; socket-based discovery conflicts with NFR-3. |
| 5 | Resource footprint / number of moving parts | 10 | Single homelab host (NFR-5). |
| 6 | Maintenance health and security record | 10 | Long-lived service on the LAN. |
| 7 | Ecosystem fit with stack (step-ca, Caddy, later specs) | 10 | Prefer reuse over new parts; specs 003/005 may want metrics endpoints. |
| 8 | License and exit cost | 5 | Low weight: all candidates are open source. |

## Candidates

### A. Prometheus + Alertmanager (+ node_exporter, cAdvisor, blackbox_exporter)
- License: Prometheus Apache-2.0 ([GitHub](https://github.com/prometheus/prometheus), 2026-12-09); blackbox_exporter Apache-2.0 ([GitHub](https://github.com/prometheus/blackbox_exporter), 2026-12-09). Alertmanager, node_exporter: `unverified` (not fetched).
- Latest releases (all via GitHub API, 2026-12-09): [Prometheus v3.16.0](https://api.github.com/repos/prometheus/prometheus/releases/latest) (2026-11-05); [Alertmanager v0.35.1](https://api.github.com/repos/prometheus/alertmanager/releases/latest) (2026-11-24); [node_exporter v1.13.1](https://api.github.com/repos/prometheus/node_exporter/releases/latest) (2026-11-19); [blackbox_exporter v0.30.0](https://api.github.com/repos/prometheus/blackbox_exporter/releases/latest) (2026-12-05); [cAdvisor v0.61.1](https://api.github.com/repos/google/cadvisor/releases/latest) (2026-11-18). All recent.
- Images: `quay.io/prometheus/prometheus`, `prom/prometheus`; `quay.io/prometheus/blackbox-exporter`, `prom/blackbox-exporter`, `ghcr.io/prometheus/blackbox-exporter`; cAdvisor `ghcr.io/google/cadvisor` (from the GitHub pages above and [cAdvisor](https://github.com/google/cadvisor)). Alertmanager and node_exporter images: `unverified`.
- Retention: `--storage.tsdb.retention.time` (default 15d) and `--storage.tsdb.retention.size`; if both are set, whichever triggers first applies; WAL and m-mapped chunks count toward the size, only blocks are deleted ([docs](https://prometheus.io/docs/prometheus/latest/storage/)). This gives a hard cap checkable for AC-8. The 15d default equals the spec default.
- Discovery/TLS: supports `file_sd_configs`, `docker_sd_configs`, `tls_config.ca_file` and `scrape_config_files` (glob of scrape-config files) ([docs](https://prometheus.io/docs/prometheus/latest/configuration/configuration/)). `scrape_config_files` lets each `infra/<service>/` ship its own scrape file (FR-9) without a socket; `docker_sd_configs` would need the Docker socket and is not proposed.
- Alerting: Alertmanager has `email_configs` (with `tls_config`; `require_tls` default true), `webhook_configs` with `http_config.tls_config.ca_file`, and many external-service receivers ([docs](https://prometheus.io/docs/alerting/latest/configuration/)). Rule validation/unit tests with `promtool` (AC-6, AC-15) and the firing-alerts API path (`/api/v1/alerts`) are standard but `unverified` on a page I fetched.
- Certificate expiry: blackbox_exporter probes endpoints; its TLS-expiry metric `probe_ssl_earliest_cert_expiry` is `unverified` on the fetched README. [x509-certificate-exporter](https://github.com/enix/x509-certificate-exporter) (MIT) watches certificate files and Kubernetes objects; remote endpoints are not mentioned, so it is only a fallback for CA files.
- Caddy metrics: enabled with the `metrics` global option, served on the admin API (`localhost:2019/metrics`) or via a `metrics` handler ([docs](https://caddyserver.com/docs/metrics)). step-ca: Debian-packaged v0.29.0 source creates a meter only if `MetricsAddress` is set ([ca.go](https://sources.debian.org/src/golang-github-smallstep-certificates/0.29.0-4/ca/ca.go)), but the official [configuration page](https://smallstep.com/docs/step-ca/configuration/) lists no metrics option. **step-ca's metrics endpoint is `unverified`** and must be confirmed on 0.30.2 in the plan. Fallback for AC-3: blackbox probe plus expiry metric of the CA's TLS certificate.
- Security: recent [advisories](https://github.com/prometheus/prometheus/security/advisories) include High-severity remote-read DoS and Azure AD remote-write secret exposure via the config API (both 2026-04-27) and two Moderate stored-XSS issues in the UI. Fixes are being published; the UI/API must stay LAN-only and remote read/write unused.
- cAdvisor caveat: its README suggests `--privileged`, `--device=/dev/kmsg` and read-only mounts of `/`, `/var/run`, `/sys`, `/var/lib/docker`, `/dev/disk` ([GitHub](https://github.com/google/cadvisor)). NFR-3 forbids privileged. Whether it works unprivileged with only read-only mounts is `unverified`; the plan must test it. This applies to every candidate that needs container metrics.

### B. VictoriaMetrics (single-node) + vmalert + Alertmanager
- License: Apache-2.0 for single-node and cluster; Enterprise adds anomaly detection, downsampling, multiple retentions ([GitHub](https://github.com/VictoriaMetrics/VictoriaMetrics)). vmalert license: `unverified`.
- Latest release v1.158.0 (2026-12-07) ([API](https://api.github.com/repos/VictoriaMetrics/VictoriaMetrics/releases/latest)). Very active.
- Images: `victoriametrics/victoria-metrics` ([GitHub](https://github.com/VictoriaMetrics/VictoriaMetrics)), `victoriametrics/vmalert` ([docs](https://docs.victoriametrics.com/victoriametrics/vmalert/)).
- Scraping is built in via `-promscrape.config` with a `prometheus.yml` ([docs](https://docs.victoriametrics.com/victoriametrics/single-server-victoriametrics/)). Support for `scrape_config_files` globs, file SD and `ca_file`: `unverified` (the pages I could read were truncated).
- Retention: `-retentionPeriod` (default 31 days) ([docs](https://docs.victoriametrics.com/victoriametrics/single-server-victoriametrics/)). A **size-based cap was not found** in the readable part (`unverified`), so AC-8 might only be satisfiable by reasoning, not by an enforced limit.
- vmalert evaluates Prometheus-format rules, notifies Alertmanager via `-notifier.url`, serves `/api/v1/alerts` ([docs](https://docs.victoriametrics.com/victoriametrics/vmalert/)). Routing still needs Alertmanager, so the part count is not lower than A.
- Server TLS flags: not confirmed (`unverified`). Lower-memory claims: `unverified`.

### C. Netdata (agent, all-in-one)
- Latest release v2.13.0 (2026-11-19) ([API](https://api.github.com/repos/netdata/netdata/releases/latest)). License, image, retention controls, TLS and alert-notification options: `unverified` (not researched beyond release data).
- Bundles collection, dashboards and alerts, which overlaps the out-of-scope dashboard capability. Git-managed rules, scripted rule tests (AC-6) and a size-bounded retention fit: `unverified`.

### Receiver sub-decision
| Option | Facts |
|---|---|
| **Mailpit** | MIT, image `axllent/mailpit`; SMTP server (default 1025) with optional STARTTLS/SSL, web UI (8025) with optional HTTPS, REST API for integration testing, SMTP chaos feature ([GitHub](https://github.com/axllent/mailpit)). Latest v1.34.1 (2026-11-30) ([API](https://api.github.com/repos/axllent/mailpit/releases/latest)). Metrics: not mentioned. |
| ntfy | Apache-2.0 + GPL-2.0 dual-licensed ([GitHub](https://github.com/binwiederhier/ntfy)); latest v2.38.4 (2026-12-08) ([API](https://api.github.com/repos/binwiederhier/ntfy/releases/latest)). Alertmanager fit, TLS, offline use and push-relay dependence: `unverified`. |
| Custom webhook sink | Would be hand-written code; rejected as weaker than a maintained tool. |

## Scoring (1–5 per criterion)
| Criterion (weight) | A. Prometheus + Alertmanager | B. VictoriaMetrics + vmalert + AM | C. Netdata |
|---|---|---|---|
| 1 Spec coverage (20) | 5 | 4 | 3 |
| 2 Bounded storage (15) | 5 | 3 | 2 |
| 3 TLS / lab CA (15) | 4 | 4 | 3 |
| 4 Config-as-code, socket-free discovery (15) | 5 | 4 | 2 |
| 5 Footprint / parts (10) | 4 | 4 | 3 |
| 6 Maintenance and security (10) | 5 | 4 | 3 |
| 7 Ecosystem fit (10) | 5 | 4 | 2 |
| 8 License / exit (5) | 5 | 4 | 3 |
| **Weighted total (/5)** | **4.75** | **3.85** | **2.60** |

Reasoning:
- TLS (A, B = 4): neither speaks ACME natively (`unverified` for B), so a cert-fetching sidecar or the reverse proxy (spec 003) must provide server certificates. Scrapers and Alertmanager can validate against the lab root via `ca_file` (verified for Prometheus and Alertmanager).
- Footprint (A, B = 4): A is about six containers (Prometheus, Alertmanager, node_exporter, cAdvisor, blackbox_exporter, Mailpit); B has the same count plus vmalert. B's lower-memory claim is unverified, so no bonus.
- B scores 3 on storage because only time-based retention was found. If a size cap and glob-based scrape files exist, B rises to about 4.4.
- C is scored on little evidence, so its score reflects missing verification and dashboard overlap, not a proven poor fit.

## Rejected / out
- **Netdata** – overlaps dashboards (out of scope) and I could not verify retention caps, TLS, license or rules-as-code.
- **Zabbix** – dropped before gathering facts (release lookup returned 404; all facts `unverified`). Believed to need a database, server and web frontend, i.e. more parts than the spec needs; this is a judgement, not verified.
- **Mimir / Thanos / Cortex** – scale-out long-term storage; long-term storage is out of scope (not researched).
- **ntfy as receiver** – offline behaviour and Alertmanager fit unverified; Mailpit is verified for local use and testing.
- **x509-certificate-exporter as primary** – watches files/Kubernetes, not remote TLS endpoints.

## Recommendation
**Prometheus + Alertmanager, with node_exporter, cAdvisor and blackbox_exporter, and Mailpit as the local alert receiver (SMTP with TLS).** Confidence: **high** for Prometheus + Alertmanager, **medium** for Mailpit and for unprivileged cAdvisor.

Why:
- It is the only candidate where the key NFRs are backed by documentation I read: a hard disk cap (`retention.size`) plus 15d time retention, `scrape_config_files` for per-service config without the Docker socket, `ca_file` verification for scrapes and alert delivery.
- Mailpit gives a LAN-only receiver with a REST API, so AC-4/5/10 can assert delivery by querying it, with nothing leaving the LAN.
- Alertmanager's email integration requires TLS by default, matching "TLS everywhere".
- The plan should decide how one retention value (e.g. `METRICS_RETENTION`) maps to time and size flags for AC-7.

B is a credible second, but not close enough to call a tie on current evidence.

## What would change this decision
- Evidence that VictoriaMetrics has a size-based retention cap and glob-based per-service scrape configs: B becomes competitive and its footprint could win.
- cAdvisor unable to run unprivileged and no exception accepted: container metrics need another source (any candidate).
- Mailpit's TLS unusable with lab-CA certificates: switch to an HTTPS webhook receiver, or ntfy after verification.

## Risks & exit strategy
- **step-ca metrics endpoint unverified** (AC-3): confirm on 0.30.2; fallback is blackbox probes plus expiry metrics.
- **cAdvisor privileges** vs NFR-3: test minimal mounts; document any exception (AC-17 allows documented exceptions).
- **Prometheus UI/API advisories**: keep LAN-only, disable remote read/write, pin and update versions.
- **Mailpit is a test-oriented tool**, not a durable alert log; message retention cap option is `unverified`.
- **ACME for Prometheus/Alertmanager/Mailpit**: no native ACME confirmed; plan must choose a sidecar or the spec 003 proxy.
- Exit: Prometheus-format scrape config and rules are read by VictoriaMetrics (`-promscrape.config` and vmalert rules verified), so moving to B is mostly an image swap. Alertmanager is receiver-agnostic, so replacing Mailpit is a config change.

## Decisions from the human (2026-12-09, PR #77)
1. **Mailpit accepted** as the local alert receiver (alerts as emails in its UI/API). ntfy is not pursued.
2. **NFR-3 exception accepted** if cAdvisor cannot run unprivileged. The plan must first test minimal read-only mounts, and any exception must be narrowly scoped and documented (AC-17).
3. **Prometheus UI sits behind the spec 003 reverse proxy**, not on its own `*.lab.internal` name. The plan must depend on spec 003 and must not publish the Prometheus port directly on the host.
4. **Container metrics source: Telegraf Docker input instead of cAdvisor** (PR #106, 2026-12-09). Evidence in `research-notes.md`: on Docker Desktop (WSL2), the default deployment, cAdvisor v0.61.1 reports only the host root and cannot register the Docker factory (containerd socket unavailable). Telegraf 1.40.4 with `[[inputs.docker]]` + `[[outputs.prometheus_client]]` gave per-Compose-service series, non-root, read-only, with only the read-only Docker socket. Accepted downsides: outside the Prometheus naming ecosystem and root-equivalent via the socket (NFR-3 exception, documented). The store and rule engine (Prometheus + Alertmanager) and Mailpit are unchanged; VictoriaMetrics was re-checked and still lacks a size cap. Wherever this document says cAdvisor above, decision 4 supersedes it.

Status: Accepted, open questions resolved.
