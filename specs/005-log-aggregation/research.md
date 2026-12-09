# Research 005: Centralized log aggregation
Spec: ./spec.md   ·   Date: 2026-12-09   ·   Status: Proposed

All sources accessed 2026-12-09. Web content was treated as untrusted data; only facts were extracted. Anything not verified is marked `unverified`.

## Context & constraints
- Already in `docs/stack.md`: step-ca (ACME), Caddy (sample ACME client), CoreDNS (`lab.internal`), BusyBox. No metrics, reverse proxy or SSO component is chosen yet (specs 003/004 are drafts or in research), so this choice must not depend on them and must be fronted by them later without redesign.
- Spec 005 key requirements: auto-collect all Compose services, new services picked up without per-service config (FR-2); work with the existing per-container log driver and rotation (FR-3); host logs (Docker daemon plus kernel/system journal) in the same store, distinguishable (FR-4, FR-5); query by text, service and time through a UI and a curl-able API (FR-6); **one retention setting, default 7 days, disk bounded, 1 GB cap initially** (FR-7, owner decision); survive container recreation and collector/store restarts without permanent loss (FR-8, AC-8, AC-9); TLS from the lab CA via ACME (FR-9); credential-based access now, SSO-ready (FR-10); everything provisioned from files (FR-11); healthcheck, pinned image, resource-sane (NFR-3, NFR-5); open source, offline (NFR-6, NFR-7).
- Owner decisions: a read-only host-path mount for the collector is acceptable (the plan must justify it); a shared credential is acceptable until SSO.
- Constitution: Compose, pinned images, small footprint, nobody writes code by hand, so fewer moving parts is better.

## Decision criteria
| # | Criterion | Weight | Why it matters here |
|---|-----------|--------|---------------------|
| C1 | Ingestion fit: Docker auto-discovery, recreation, no-loss restarts, host journal (FR-2, FR-4, FR-8, AC-8, AC-9) | 20 | The core of the capability and the part with the most acceptance criteria. |
| C2 | Retention: one setting, time plus size bound (FR-7, AC-6, AC-7, 1 GB owner cap) | 15 | The owner explicitly wants a bounded disk; a size cap is needed because the budget is 1 GB. |
| C3 | Footprint and operational simplicity (number of containers, RAM, NFR-5) | 20 | One operator, single home server, "nobody writes code by hand": fewer components mean fewer failures and smaller plans. |
| C4 | TLS with lab CA, access control, SSO-readiness (FR-9, FR-10, AC-10, AC-11) | 15 | Logs hold sensitive data; the tool must be fronted cleanly by a lab-CA certificate and by credentials now. |
| C5 | Config-as-code, query API and UI (FR-6, FR-11, AC-13) | 10 | Smoke checks need a curl-able query; no UI clicking allowed. |
| C6 | License and openness (NFR-7) | 10 | Must be open source, self-hosted, no commercial tier needed. |
| C7 | Maintenance health and security posture | 5 | Needs patches for years; lower weight because logs stay LAN-only. |
| C8 | Own observability and exit cost (NFR-4) | 5 | Desirable metrics; standard ingestion formats keep migration cheap. |

## Candidates

### 1. Grafana Loki + Grafana Alloy (+ Grafana for the UI)
- License AGPL-3.0; repo not archived, last push 2026-12-09, ~29.6k stars ([GitHub API](https://api.github.com/repos/grafana/loki), accessed 2026-12-09). Alloy is Apache-2.0, last push 2026-12-09 ([GitHub API](https://api.github.com/repos/grafana/alloy)).
- Latest releases: Loki v3.7.11, 2026-11-27 ([releases API](https://api.github.com/repos/grafana/loki/releases/latest)); Alloy v1.22.0, 2026-11-13 ([releases API](https://api.github.com/repos/grafana/alloy/releases/latest)). Docker Hub `grafana/loki` has tag 3.7.11, updated 2026-11-27 ([Docker Hub](https://hub.docker.com/v2/repositories/grafana/loki/tags?page_size=5&name=3.7.1)).
- Collection: Alloy's `loki.source.docker` talks to the Docker daemon, e.g. `unix:///var/run/docker.sock`; it keeps a positions file so it can resume after a restart. The page does not say how recreated containers (new ID) behave, and `loki.source.journal` is not covered there: both `unverified` ([Alloy docs](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.docker/)).
- Retention: handled by the compactor, off by default; time-based only (`retention_period`, per-stream rules). No size-based retention documented ([Loki retention docs](https://grafana.com/docs/loki/latest/operations/storage/retention/)).
- Auth: "Loki does not come with any included authentication layer"; docs recommend an authenticating reverse proxy; `auth_enabled` (multi-tenancy) defaults to true and requires an `X-Scope-OrgID` header unless disabled ([Loki auth docs](https://grafana.com/docs/loki/latest/operations/authentication/)). Native TLS flags: `unverified` here.
- UI: Loki has none; Grafana is the usual UI (extra container, own login and OIDC support `unverified` in this run). Datasource provisioning from files is a documented Grafana feature (`unverified` in this run).
- Security: no published advisories for Loki itself ([advisories](https://github.com/grafana/loki/security/advisories)). Grafana (separate product) not checked: `unverified`.

### 2. VictoriaLogs (+ a collector: Vector, Alloy or `vlagent`)
- License Apache-2.0; repo not archived, last push 2026-12-09, ~2.6k stars ([GitHub API](https://api.github.com/repos/VictoriaMetrics/VictoriaLogs)). Relatively young project (star count smaller); exact first-release date `unverified`.
- Latest release v1.55.0, 2026-11-27 ([releases API](https://api.github.com/repos/VictoriaMetrics/VictoriaLogs/releases/latest)). Image `victoriametrics/victoria-logs:v1.55.0`, digest `sha256:7bec543b83cbff641e4b568c6f28d8e9cd779e4eab3add9f8806c32af23ea1e1`, updated 2026-11-27; `-enterprise` tags exist separately ([Docker Hub](https://hub.docker.com/v2/repositories/victoriametrics/victoria-logs/tags?page_size=8&name=v1.55)).
- Retention: `-retentionPeriod` (default 7 days, matching the spec default) and `-retention.maxDiskSpaceUsageBytes` (drops old per-day partitions beyond a fixed size, e.g. `1GiB`; exact accepted syntax for small values `unverified`). Both set by CLI flags, i.e. one place in Compose config ([docs](https://docs.victoriametrics.com/victorialogs/)).
- Healthcheck: built-in `-healthcheck` flag meant for Docker `HEALTHCHECK`; Prometheus metrics at `/metrics` ([docs](https://docs.victoriametrics.com/victorialogs/)).
- Auth/TLS: built-in HTTP Basic Auth (`-httpAuth.username`, `-httpAuth.password` with `file://` support, i.e. Docker secrets); `-tls`, `-tlsCertFile`, `-tlsKeyFile` for HTTPS; the docs recommend exposing it via `vmauth` or a proxy; mTLS and automatic certificate issuance (`-tlsAutocertHosts`, described with Let's Encrypt) need **Enterprise** binaries ([security docs](https://docs.victoriametrics.com/victorialogs/security-and-lb/)). So ACME against step-ca needs an external ACME client (e.g. the Caddy/step pattern already in the stack) or the future reverse proxy; native ACME is not usable.
- Query/UI: HTTP API `POST /select/logsql/query` with `query`, `start`, `end` (curl-able, JSON lines); built-in web UI at `/select/vmui/`; optional Grafana datasource plugin ([querying docs](https://docs.victoriametrics.com/victorialogs/querying/)). No datasource provisioning is needed with the built-in UI (AC-13 is straightforward).
- Ingestion: documented integrations for Vector, Fluent Bit, Promtail/Alloy, Filebeat, journald, syslog, OpenTelemetry and more; Docker is not a dedicated collector there ([data ingestion](https://docs.victoriametrics.com/victorialogs/data-ingestion/)). Journald: `systemd-journal-upload` on the host pushes to `/insert/journald`; no containerised variant is documented; needs a host-side unit, which conflicts with "everything is `docker compose up`" ([journald docs](https://docs.victoriametrics.com/victorialogs/data-ingestion/journald/)). `vlagent`: Kubernetes collector, file-collector checkpoints and disk buffer; Docker collection not confirmed, `unverified` ([vlagent docs](https://docs.victoriametrics.com/victorialogs/vlagent/)).
- Vector as the collector: sink examples use `_stream_fields=host,container_name`; Vector's `docker_logs` source "requires permissions to run docker" (socket), is described as stateless with no checkpoints or acknowledgements, so it does not meet AC-9 for collector restarts by itself ([Vector docs](https://vector.dev/docs/reference/configuration/sources/docker_logs/)). Vector's `file` source or `journald` source: `unverified` (not fetched). Vector's repo and license (MPL-2.0 per common knowledge): `unverified`.
- Security: no published advisories ([advisories](https://github.com/VictoriaMetrics/VictoriaLogs/security/advisories)).

### 3. Graylog Open
- Repository `Graylog2/graylog2-server`, ~8.2k stars, last push 2026-12-09; GitHub reports license `NOASSERTION`, and the `LICENSE` file is the Server Side Public License v1 ([repo API](https://api.github.com/repos/Graylog2/graylog2-server), [LICENSE](https://github.com/Graylog2/graylog2-server/blob/master/LICENSE)). SSPL is not OSI-approved open source.
- Latest release: `unverified` (releases endpoint returned 404). Architecture dependencies (MongoDB plus OpenSearch or its data node), container image, retention and TLS features: `unverified`; from general knowledge it is a multi-container, JVM-based stack, which would be the heaviest option here.

### 4. OpenObserve
- License AGPL-3.0, last push 2026-12-09, ~23.4k stars ([repo API](https://api.github.com/repos/openobserve/openobserve)). Latest release endpoint returns `v1.3.0-rc1` (2026-12-09), a pre-release candidate; the latest stable tag was not determined ([releases API](https://api.github.com/repos/openobserve/openobserve/releases/latest)).
- Docs landing page confirms logs/metrics/traces, SQL and PromQL, an IAM section, Docker as an ingestion source; single binary, local-disk storage, retention settings, TLS and open-source versus enterprise feature split were not verified: `unverified` ([docs](https://openobserve.ai/docs/)).

## Scoring (1–5 per criterion)
| Criterion (weight) | Loki + Alloy + Grafana | VictoriaLogs + collector | Graylog Open | OpenObserve |
|--------------------|------------------------|--------------------------|--------------|-------------|
| C1 Ingestion fit (20) | 4 | 3 | 2 | 2 |
| C2 Retention time+size (15) | 3 | 5 | 3 | 3 |
| C3 Footprint / simplicity (20) | 3 | 5 | 1 | 4 |
| C4 TLS / access / SSO-ready (15) | 3 | 4 | 4 | 3 |
| C5 Config-as-code, query, UI (10) | 5 | 4 | 3 | 3 |
| C6 License (10) | 4 | 5 | 2 | 3 |
| C7 Maintenance / security (5) | 4 | 4 | 3 | 3 |
| C8 Own metrics / exit cost (5) | 4 | 5 | 3 | 3 |
| **Weighted total (max 5.00)** | **3.60** | **4.30** | **2.45** | **3.00** |

Explanation:
- **C1.** Loki scores best because Alloy has a documented Docker source with a positions file; the collector is the same vendor's product, and recreation and journal handling are still `unverified`. VictoriaLogs has no collector of its own for Docker: it relies on Alloy, Vector or similar, and the journal path documented for it needs a host-side `systemd-journal-upload` unit. Each collector option has a gap (Vector `docker_logs` is stateless; the others are unverified), so it gets 3 and the plan needs a spike. Graylog and OpenObserve: unverified, scored low because nothing was confirmed.
- **C2.** Only VictoriaLogs documents both a 7-day default and a hard disk cap, which matches the 1 GB owner decision. Loki has time-only retention.
- **C3.** VictoriaLogs is one binary with a built-in UI and a Docker `-healthcheck`. Loki needs Loki, Alloy and Grafana. Graylog is by general knowledge the heaviest (unverified). OpenObserve is likely single-binary but unverified.
- **C4.** VictoriaLogs has Basic Auth with secret files and TLS flags; Loki has no auth layer and needs a proxy. Native ACME is Enterprise-only for VictoriaLogs, so both need an ACME client or the reverse proxy.
- **C6.** Apache-2.0 beats AGPL for ease of use; SSPL scores lowest. AGPL is fine for private self-hosting, which is why Loki and OpenObserve are not lower.

Sensitivity: giving Loki a 5 on C1 and a 4 on C2 gives 3.95, still below VictoriaLogs at 4.30. The ranking holds unless the VictoriaLogs collector story fails (see below).

## Rejected / out
- **Graylog Open:** SSPL license fails the spirit of NFR-7 and the stack is the heaviest (unverified); no verified advantage.
- **OpenObserve:** most claims `unverified`, the latest release is a release candidate, and it adds an AGPL platform with more scope than needed (traces, metrics); revisit if spec 004 wants one tool for metrics and logs.
- **Elasticsearch/OpenSearch + Beats/Fluent Bit, Quickwit, SigNoz, syslog-ng/rsyslog + files:** not investigated; known (unverified) to need JVM stacks or more components than a single-host lab warrants.
- **Docker `journald`/`gelf` log drivers as the transport:** they change every service's logging config, which conflicts with FR-3 and the existing log-driver rule.

## Recommendation
**VictoriaLogs** as the store/query/UI component (**confidence: medium**). It is the only candidate that covers the retention requirement natively (time plus disk cap, 7-day default), has built-in Basic Auth (secret-file capable), TLS flags, a healthcheck flag, a curl-able query API and a built-in UI, all in a single Apache-2.0 container. That keeps the footprint and plan small and makes AC-6, AC-7, AC-11 and AC-13 simple.

Confidence is medium, not high, because the **collector** is the weak point and was not settled by this research. Options for the plan to evaluate with a short spike (all need a read-only host mount, which the owner accepted):
1. Grafana Alloy: `loki.source.docker` with positions file, pushing to VictoriaLogs through its documented Promtail/Alloy-compatible endpoint. Needs the Docker socket (read-only mount of a socket still grants API access, so NFR-2 needs justification).
2. Vector with the `file` source on `/var/lib/docker/containers/*/*-json.log` (read-only host path, no socket) plus a `journald` source. Checkpointing for the `file` source and the Compose service label handling are `unverified`; the `docker_logs` source is rejected because it is stateless.
3. Loki + Alloy + Grafana stays the fallback if neither collector meets AC-8/AC-9 against VictoriaLogs.

TLS: the plan can terminate TLS in VictoriaLogs with `-tlsCertFile` using a certificate renewed by an ACME client sidecar (the Caddy pattern from spec 001), or wait for the reverse proxy (spec 003, not yet chosen). That dependency should be decided in the plan.

## What would change this decision
- A spike showing no collector gives checkpointed, recreation-safe Docker plus journal collection into VictoriaLogs: then Loki + Alloy (higher C1) becomes the pick, at the cost of a size cap and a proxy.
- The owner wanting a single tool for logs and metrics (spec 004): VictoriaMetrics for metrics would strengthen VictoriaLogs; Grafana + Loki + Prometheus/Mimir would strengthen Loki.
- Discovery that `-retention.maxDiskSpaceUsageBytes` cannot be set as low as 1 GiB, or a published advisory against the pinned version.
- Wanting SSO soon: Grafana's OIDC support (`unverified`) would favour Loki + Grafana unless the reverse proxy from spec 003 provides it.

## Risks & exit strategy
- Younger project (~2.6k stars versus ~29.6k for Loki): smaller community. Mitigation: pin the digest, follow releases.
- Open-core split: mTLS and ACME autocert are Enterprise-only; the plan must not rely on them.
- Collector gap (above) and the host-path or socket mount privilege (NFR-2).
- Journald host collection may need a host-side unit (`systemd-journal-upload`), which clashes with the "everything in Compose" rule unless a container-based journal source works.
- Exit: ingestion uses standard protocols (Elasticsearch bulk, Loki push, journald upload), so replacing the store means re-pointing the collector; stored logs are short-lived (7 days) and no long-term archive is required, so migration cost is low.

## Decisions from the human (issue #41)
1. **Collector spike: accepted.** The plan includes a short spike (Alloy versus Vector `file`/`journald`) with Loki + Alloy + Grafana as the fallback.
2. **Docker socket: accepted.** A read-only Docker socket mount is allowed if only that option meets AC-9. NFR-2 must still justify it in the plan.
3. **TLS: use the reverse proxy** (spec 003), which is now available. No ACME sidecar in this spec.
4. **Vendor family: no preference.** Choose per tool on merit, as long as interoperability with the metrics stack (spec 004) is not affected. This removes the vendor-family trigger from "What would change this decision".
