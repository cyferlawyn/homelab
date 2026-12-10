# Research 006: Dashboards and visualization for metrics and logs
Spec: ./spec.md   ·   Date: 2026-12-10   ·   Status: Proposed

All sources accessed 2026-12-10. Web content was treated as untrusted data; only facts were extracted. Anything not verified is marked `unverified`. The documentation hosts `grafana.com`, `docs.victoriametrics.com`, `perses.dev` and `openobserve.ai` were not reachable from the research environment (DNS failure), so documentation-level claims for the candidates come from GitHub pages and search-result summaries and are marked accordingly. The plan's first task must verify them (see Open questions).

## Context & constraints
- Already in `docs/stack.md`: Prometheus v3.16.0 (metrics store, behind the ingress at `prometheus.lab.internal`), VictoriaLogs v1.55.0 (log store, Basic Auth, behind the ingress at `logs.lab.internal`, query API `POST /select/logsql/query`, own UI), blackbox_exporter (`probe_ssl_earliest_cert_expiry`), step-ca, Caddy ingress with per-name ACME, CoreDNS, Mailpit.
- Spec 006 key requirements: one UI over **both existing stores** (FR-2); dashboards, data sources and folders provisioned from files, read-only in the UI, exploration allowed (FR-3, FR-4); host, container, certificate (incl. root/intermediate) and log views (FR-5 to FR-8); TLS from the lab CA through the ingress, no `-k` (FR-9); one shared credential now, SSO-ready (FR-10); minimal changes to 004/005 services, existing UIs untouched (FR-11); healthcheck, pinned image, small footprint, offline once images are pulled, open source (NFR-3, NFR-5 to NFR-7); testable through a CLI/API in smoke checks (AC-3 to AC-9).
- Owner decisions (spec interview): read-only provisioned content with exploration allowed; shared admin credential; implementation after 004/005 land.
- The tool must read from stores that already exist. A tool that needs its own ingestion pipeline duplicates 004/005.

## Decision criteria
| # | Criterion | Weight | Why it matters here |
|---|-----------|--------|---------------------|
| C1 | Data-source fit: reads existing Prometheus and VictoriaLogs without changing them (FR-2, FR-8, FR-11, AC-5, AC-6) | 25 | The whole capability is one UI over two stores that are already chosen. |
| C2 | Config-as-code: provisioned dashboards/data sources/folders, read-only in the UI, curl-able API for checks (FR-3, FR-4, AC-4, AC-8, AC-9, AC-10) | 20 | "Nobody builds dashboards by hand" and the byte-identical recreate test. |
| C3 | TLS with the lab CA to the stores, local credential now, SSO-ready (FR-9, FR-10, AC-2, AC-3) | 15 | Metrics and logs are sensitive; SSO specs 007/008 follow. |
| C4 | Maintenance health and security posture | 15 | A UI that holds credentials to both stores needs timely patches. |
| C5 | Footprint and operational simplicity (NFR-3, NFR-5) | 10 | Single home server, one operator, fewer containers is better. |
| C6 | License, openness, works offline (NFR-6, NFR-7) | 10 | Open source, no SaaS; plugin installs must not need the internet at runtime. |
| C7 | Exit cost: dashboards stay portable, standard data-source protocols | 5 | Avoids lock-in; lower weight, the dashboards are small. |

## Candidates

### 1. Grafana OSS (+ VictoriaLogs data source plugin)
- Latest release v13.4.0, 2026-12-08, with security notes listing CVE fixes; patch releases for the 13.3, 13.2, 13.1, 13.0 and 12.4 lines were published the same day, which shows backports to several lines ([GitHub releases](https://github.com/grafana/grafana/releases), accessed 2026-12-10).
- Image `grafana/grafana`, Docker Hub verified publisher Grafana Labs. Newest stable tag seen: `13.3.3` (also `13.3`), amd64 digest `sha256:2bffd29b5a58a36c1ad6018638ad6cc20c6f7f957e060c666b2d2ecea71888db`, compressed size 488.58 MB; `-slim` variants about 300 MB; `13.4.0` was not yet on the first page of tags, so the pin must be re-verified ([Docker Hub](https://hub.docker.com/r/grafana/grafana/tags), accessed 2026-12-10).
- License: a search result about GrafanaCON2026 states Grafana, Loki and Tempo are licensed AGPLv3 ([Grafana blog tag page](https://grafana.com/tags/licensing/), accessed 2026-12-10); the repository license file itself was not read (GitHub returned 504): `unverified`.
- Security posture: several advisories in 2026 (e.g. a critical and a high fix in the 2026-03-25 release, later XSS and access-control advisories) as listed in search results ([security advisories](https://grafana.com/security/security-advisories/), accessed 2026-12-10); listings were inconsistent across cached pages, so exact IDs and OSS applicability are `unverified`. Fixes are shipped quickly across supported lines.
- VictoriaLogs data source: a plugin (`victoriametrics-logs-datasource`) exists; provisioning is by a data-source YAML file with `access: proxy` and the VictoriaLogs URL; in Docker it is installed by `GF_INSTALL_PLUGINS` at container start ([plugin page](https://grafana.com/grafana/plugins/victoriametrics-logs-datasource/), [VictoriaMetrics docs](https://docs.victoriametrics.com/victorialogs/victorialogs-datasource), via search summary, accessed 2026-12-10). Whether installation needs the internet at start and whether an offline/pre-baked plugin path works: `unverified`. Plugin signing status and Basic Auth/custom-CA options: `unverified`.
- Prometheus data source is built in; file provisioning of data sources and dashboards, `allowUiUpdates`, `disableDeletion` and `editable: false`: from general knowledge of Grafana, `unverified` in this run (docs host unreachable).
- Authentication: local admin user and OIDC/generic OAuth in OSS, `/api/health` for the healthcheck and `__FILE` secrets: `unverified` in this run.

### 2. Perses
- License Apache-2.0, CNCF Sandbox project, 2.6k stars; latest release 0.55.1, 2026-11-02; 0.55.0 (2026-10-21) states it "fixes a large number of security vulnerabilities, several of them critical" and makes an encryption key mandatory when authentication is enabled ([repo](https://github.com/perses/perses), [releases](https://github.com/perses/perses/releases), accessed 2026-12-10). A report of an older "latest" (0.54.0) from the same page was contradicted by the verbatim page text and is not relied on.
- Security: ten published advisories between 2026-10-21 and 2026-11-05, among them critical ones (forged JWTs signed with a hardcoded default key, SSRF in the datasource proxy, XSS in dashboard links) ([advisories](https://github.com/perses/perses/security/advisories), page 1 of 2, accessed 2026-12-10). Affected and fixed versions are not stated on the page; the newest (2026-11-05) postdates 0.55.1.
- Features from release notes: folder-watching provisioning, multi-file provisioning, bcrypt user provisioning, OIDC claim-based roles, dashboard lock mode, datasource proxy denying loopback and cloud-metadata destinations by default ([releases](https://github.com/perses/perses/releases)). Read-only guarantee of provisioned content and Basic-Auth user setup: `unverified`.
- Data sources: `perses/plugins` (Apache-2.0) includes `prometheus`, `table`, `logstable`, `victorialogs`, `loki`, `tempo` ([plugins repo](https://github.com/perses/plugins), accessed 2026-12-10). A VictoriaLogs integration is described as available since v0.53.0-beta.2 ([VictoriaMetrics docs via search](https://docs.victoriametrics.com/victorialogs/integrations/perses/)); install and offline use: `unverified`. Custom-CA TLS to data sources: `unverified`.
- Image `persesdev/perses`: the first page of tags shows only `main-*` development builds (e.g. `main-latest` digest `sha256:c248ac70267b7d01ecee0ff21767cb054e18637db1875de94ef652738ad53115`); no versioned stable tag such as `0.55.1` was seen: `unverified` ([Docker Hub](https://hub.docker.com/r/persesdev/perses/tags)). Memory footprint: not found.

### 3. OpenObserve
- OSS edition AGPL-3.0; enterprise features under a commercial licence, among them SSO (OIDC, OAuth, SAML, LDAP), advanced RBAC and federated search between its own clusters; latest stable v1.2.0 (2026-11-24), `v1.3.0-rc1` is a release candidate (2026-12-09) ([repo](https://github.com/openobserve/openobserve), [tags](https://github.com/openobserve/openobserve/tags), accessed 2026-12-10).
- It ingests data into its own storage (Parquet, S3-native); PromQL and SQL query data it holds. Querying an external Prometheus or VictoriaLogs was not found; the evidence points to no. The docs host was unreachable, so this is a "likely no", not a confirmed one.

### 4. No new tool (Prometheus UI + VictoriaLogs built-in UI)
- Already deployed (specs 004/005). It has no combined view, no provisioned dashboards (FR-3, FR-7, FR-8) and no certificate dashboard, so it can only be a baseline and cannot satisfy the spec.

## Scoring (1–5 per criterion)
| Criterion (weight) | Grafana OSS | Perses | OpenObserve | No new tool |
|--------------------|-------------|--------|-------------|-------------|
| C1 Data-source fit (25) | 4 | 3 | 1 | 2 |
| C2 Config-as-code, read-only (20) | 4 | 3 | 2 | 1 |
| C3 TLS / auth / SSO-ready (15) | 4 | 3 | 2 | 3 |
| C4 Maintenance and security (15) | 4 | 2 | 3 | 4 |
| C5 Footprint / simplicity (10) | 3 | 3 | 3 | 5 |
| C6 License and offline (10) | 4 | 5 | 3 | 5 |
| C7 Exit cost (5) | 4 | 3 | 2 | 5 |
| **Weighted total (max 5.0)** | **3.90** | **3.05** | **2.10** | **3.00** |

Scoring notes:
- **C1.** Grafana has a native Prometheus data source and a VictoriaLogs plugin; one point is withheld because the plugin's offline install and custom-CA/Basic Auth options are `unverified`. Perses has equivalent plugins in its plugin repository but its VictoriaLogs path is newer and the install route is `unverified`. OpenObserve most likely cannot read external stores. The baseline has two separate UIs.
- **C2.** Both Grafana and Perses advertise file provisioning; Grafana's read-only settings are from general knowledge (`unverified`), Perses has "dashboard lock mode" and folder-watching in its notes. OpenObserve's dashboard import was not verified.
- **C3.** Local credential and OIDC are believed available in Grafana OSS (`unverified` this run); Perses lists OIDC claim roles; OpenObserve keeps SSO in the enterprise tier.
- **C4.** Grafana is a large, well-funded project that backports fixes within a day across several lines, but has frequent advisories. Perses had ten advisories in two weeks including critical authentication and proxy flaws, plus no stable image tag verified. The baseline is already in the stack.
- **C5.** Grafana is one container but a heavy image (about 490 MB compressed, about 300 MB slim). Perses footprint not found (given the same score as an unverified neutral).
- **C6.** Perses is Apache-2.0; Grafana and OpenObserve are AGPL with no commercial feature needed for this spec (SSO for OpenObserve would be). Offline plugin handling for Grafana is the open risk.

## Rejected / out
- **OpenObserve:** cannot be shown to read the existing stores (C1), would need a second ingestion path duplicating specs 004/005, and keeps SSO in its enterprise tier.
- **No new tool:** fails FR-2, FR-3, FR-7 and FR-8 by construction; kept only as the baseline.
- **Perses:** not rejected on merit, but the recent critical advisories (forged-JWT auth bypass, SSRF in the datasource proxy), the unverified stable image and the unverified VictoriaLogs install path make it the riskier first choice for a component holding credentials to both stores. It is the fallback.

## Recommendation
**Grafana OSS** with the VictoriaLogs data source plugin and the built-in Prometheus data source (**confidence: medium**). It is the only candidate that reads both existing stores without changing them, has a mature provisioning model and API for the smoke checks, and a fast patch cadence. The confidence is medium, not high, because several decisive properties could not be verified from primary documentation in this run: read-only provisioning semantics, offline plugin installation, signed-plugin handling, custom-CA and Basic Auth settings on the data sources, and OIDC availability in OSS. The plan's first task should verify them in a spike (as in spec 005) before the rest is built.

## What would change this decision
- If the VictoriaLogs plugin cannot be installed without the internet at runtime and cannot be pre-baked into a pinned image or volume: either Perses (if its VictoriaLogs plugin installs from an archive offline) or a Prometheus-only Grafana with the VictoriaLogs built-in UI linked from dashboards, which would need a spec amendment for FR-8.
- If Grafana OSS cannot enforce read-only provisioned dashboards (FR-4 / AC-8): Perses with dashboard lock mode moves up.
- If Perses publishes a stable, digest-pinnable image, a clean advisory history over a few releases and documented VictoriaLogs install: it becomes the lighter, Apache-2.0 option.
- If the owner wants SSO before implementation starts: both Grafana and Perses list OIDC; compare again then.

## Risks & exit strategy
- **Plugin supply chain:** the plugin comes from a third-party registry at install time. Mitigation: pin the plugin version and bake or cache it so runtime needs no internet (spike).
- **Security cadence:** frequent advisories; the existing image-update watch from spec 003 and issue #46 (automated update proposals) cover the pin; the UI is LAN-only behind the ingress and authentication.
- **Image size:** about 300 to 490 MB; acceptable for one container.
- **Credentials to stores:** the data sources hold the logs Basic Auth credential; pass it via Docker secret files rather than provisioned YAML in git.
- **Exit:** dashboards are JSON in git and the data sources speak PromQL and LogsQL over HTTP, so a swap to another UI re-imports the queries, not the data.

## Open questions for the human
1. Network allowlist: add `grafana.com`, `docs.victoriametrics.com` and `perses.dev` to the research environment so the unverified documentation claims above can be confirmed before the plan, or accept confirming them in the plan's spike?
2. Is Grafana's AGPL-3.0 licence acceptable? (The lab only runs it unmodified, which AGPL permits without further obligations; `unverified` from the repository file.)
3. Accept Grafana OSS as the tool (research merge = binding decision for the Architect), with Perses as the documented fallback?
