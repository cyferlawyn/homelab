# Spec 006: Dashboards and visualization for metrics and logs
Status: Approved   ·   Issue: #42   ·   Needs research: yes

## Problem / Motivation
The lab collects metrics (spec 004) and logs (spec 005), but each has its own standalone query UI. Judging the health of the lab, or correlating a metric spike with the log lines around it, means switching between tools and writing queries by hand. Nobody should build dashboards by clicking: the lab needs one web UI that shows metrics and logs together, with dashboards for the lab itself (host, containers, certificate lifetimes) provisioned from files in git, so that destroying and recreating the UI restores the identical state. It stays LAN-only, works offline and is ready to move behind SSO later.

## User stories
- As a lab operator, I want one UI with live host and container metrics, so that I can judge the state of the lab at a glance.
- As a lab operator, I want to search logs from the same UI, filtered by service and time, so that I can correlate a metric anomaly with what the services logged.
- As a lab operator, I want a certificate-lifetime view of every certificate the lab serves, including the CA chain, so that I see expiries before they cause outages.
- As a lab operator, I want dashboards, data sources and folders defined in git, so that a recreated container restores them with no manual steps and changes are reviewable.
- As a lab operator, I want the UI reachable at a `lab.internal` name over TLS from any LAN device, so that I can use it without exceptions or warnings once the lab CA is trusted.
- As a lab operator, I want access restricted by a credential for now and SSO-ready later, so that metrics and logs are not open to the LAN.

## Functional requirements
- FR-1: The capability runs as Docker Compose service(s) started by the top-level `docker compose up -d` (clean clone plus documented bootstrap), defined under `infra/<service>/` and included from `compose.yaml`.
- FR-2: One user-facing web UI presents metrics from the spec 004 store and logs from the spec 005 store. Both are configured as data sources from files.
- FR-3: Dashboards, data sources and folders are provisioned from config in git. No manual UI step is required to reach the working state.
- FR-4: Provisioned content is read-only in the UI: it cannot be changed or deleted there, and a UI change is never the source of truth. Exploration (ad-hoc queries, time range changes, unsaved views) is allowed; anything created by hand does not survive a container recreation and this is documented.
- FR-5: A host dashboard shows at least CPU, memory, disk and network of the lab host.
- FR-6: A containers dashboard shows, per Compose service, at least CPU, memory, up/running state and restart count.
- FR-7: A certificate dashboard lists every certificate served by lab services (the spec 003 ingress names, the monitoring machine endpoints and the CA endpoint) plus the root and intermediate certificates, each with its expiry time and remaining lifetime, and highlights those below the existing warning and critical thresholds of spec 004.
- FR-8: Logs from the spec 005 store are searchable from the same UI, filterable by Compose service and time range, from a provisioned view; the dashboards let the operator move from a service's metrics to that service's logs for the same time range.
- FR-9: The UI is served through the spec 003 ingress at `<name>.lab.internal` over TLS, with a certificate issued by the lab CA via ACME (spec 001), and the name resolves through the lab DNS (spec 002). No `-k` or skipped verification anywhere in docs, scripts, data source configs or CI.
- FR-10: Access requires a credential: no anonymous access to the UI or its API. For now a single shared administrator credential supplied via Docker secrets or git-ignored `.env`, with committed `*.example` placeholders only. The design allows placing the UI behind SSO (specs 007 and 008) later without redesign.
- FR-11: The data sources reach the metrics and logs stores with the credentials and TLS settings those capabilities define. Any change to a spec 004 or 005 service needed for this (for example an extra network or a read-only account) is minimal and listed explicitly in the plan. The existing Prometheus and log UIs remain unchanged and available.
- FR-12: A README section documents: what is provisioned, how to add or change a dashboard through git, the read-only rule, how to reach and authenticate, the certificate dashboard's data sources, how to run the offline check from a real LAN device, and troubleshooting.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): No secrets in git (only `*.example`). The UI is exposed only on the LAN, only over TLS and only with authentication.
- NFR-2 (security): The component gets only the access it needs to the metrics and logs stores; any privileged mode, host-path mount or Docker socket access is called out and justified in the plan.
- NFR-3 (availability): Every service has a healthcheck, restart policy, resource-sane limits, a log driver config and a pinned image version (tag, ideally digest), never `latest`, per the constitution.
- NFR-4 (observability): The component's own logs are collected by the spec 005 pipeline and its health is visible in `docker compose ps`. Exposing its own metrics for the spec 004 scraper is desirable if supported.
- NFR-5 (efficiency): Idle and steady-state resource use suits a single home server (target values set by the plan from research).
- NFR-6 (reproducibility): A clean clone plus the documented bootstrap yields the same dashboards on a clean volume with no undocumented manual steps; it works offline once images are pulled.
- NFR-7 (licensing): Components are open source and self-hosted; no cloud services, SaaS accounts or telemetry that needs the internet.

## Acceptance criteria (testable)
- AC-1: After `docker compose up -d` on a clean clone (plus documented bootstrap), all components of the capability report `healthy` (`docker compose ps` / `docker inspect`).
- AC-2: `curl --cacert <root.crt> https://<dashboards-name>.lab.internal/...` succeeds for the login page or health endpoint, the same request without the CA is rejected, and the certificate was obtained via ACME (smoke check; no `-k`, verified by a grep check in CI).
- AC-3: An unauthenticated request to the UI's data and dashboard API is rejected (401/403 or redirect to login) and an authenticated request with the documented secret-supplied credential succeeds (smoke check).
- AC-4: The provisioned dashboards for host, containers and certificates exist after start on a clean volume (smoke check lists them through the API by their provisioned identifiers).
- AC-5: Through the metrics data source, queries behind the host and container dashboards return at least one sample for host memory and for the CPU of a named Compose service (smoke check).
- AC-6: Through the logs data source, a marker line written by a sample or throwaway container is returned for its Compose service within a bounded time, and not for another service (smoke check).
- AC-7: The certificate dashboard's query returns an expiry for each of: the CA endpoint, the ingress sample service, one monitoring machine endpoint, and the root and intermediate certificates; remaining lifetimes are positive (smoke check).
- AC-8: Provisioned content is read-only: an authenticated API call attempting to modify or delete a provisioned dashboard or data source is rejected, and an ad-hoc query through the UI API still succeeds (smoke check).
- AC-9: Destroying and recreating the UI container together with its data volume restores identical dashboards: exported provisioned dashboards before and after are byte-identical (smoke check).
- AC-10: Dashboard, data source and folder definitions in git are valid: a CI check validates the files (JSON/YAML well-formed, every data source referenced by a dashboard is provisioned, no dashboard references an undefined variable) without needing the running stack.
- AC-11: `docker compose config` and CI lint verify healthcheck, restart policy, log driver config and pinned image version (no `latest`) for every new service; `gitleaks` passes; `git ls-files` contains credentials only as `*.example` files.
- AC-12: The README contains the sections listed in FR-12 (CI check that headings exist).
- AC-13: The UI name resolves via the lab DNS to the lab host from a LAN client, and a client on an internal-only network (no internet) can log in and query both data sources (smoke check on an internal Docker network, as in specs 003 and 005; manual check from a real LAN device documented).
- AC-14: Every spec 004 and 005 service keeps its behaviour: their smoke checks pass unchanged, and `git diff` of other `infra/*/compose.yaml` shows only the changes the plan lists (CI check).

## Out of scope
- Alert rule authoring beyond what spec 004 covers, and notification routing.
- Per-user dashboards, per-user accounts, and sharing dashboards outside the lab (public or snapshot links).
- Implementing SSO itself; only keeping the design compatible with adding it later.
- Replacing or removing the standalone metrics and log UIs of specs 004 and 005.
- Collecting new metrics or logs; only visualizing what specs 004 and 005 provide, apart from exposing root and intermediate certificate expiry if the plan finds it is missing.
- Dashboards for services of other hosts.

## Decisions (resolved by the owner in the spec interview)
- Certificate scope: all lab-served leaf certificates plus the root and intermediate; the plan adds an expiry data point for the root and intermediate if spec 004 does not already expose it.
- UI edits: provisioned content is read-only; exploration is allowed but not persisted.
- Local authentication: one shared administrator credential (Docker secret) until SSO exists.
- Panel set: host (CPU, memory, disk, network), containers (CPU, memory, up/restart), certificate expiry, and a searchable logs view.
- Ordering: specified now; implementation starts only after specs 004 and 005 are implemented on `main`.
- Offline check: automated on an internal-only network in CI, plus a documented manual check.
- Existing UIs: unchanged and kept alongside.
- Changes to 004/005 services: minimal and listed explicitly in the plan.

## NEEDS CLARIFICATION
None.
