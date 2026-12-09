# Spec 005: Centralized log aggregation
Status: Draft   ·   Issue: #41   ·   Needs research: yes

## Problem / Motivation
Each lab service currently logs only to its own container log (the lab's existing Docker logging setup rotates those per container). Tracing a failure across services (for example an ACME renewal that fails because of a DNS or CA problem) means logging into each service or running `docker logs` one container at a time, and rotated-away lines are lost. Host-level events are not visible next to them at all. The lab needs one searchable place that holds the logs of all Compose services and of the host, filterable by service and time, with bounded and configurable retention, so that cross-service failures can be traced without touching each service. Logs can contain sensitive data, so the store must be access-restricted and ready to sit behind SSO later. This remains LAN-only and works offline.

## User stories
- As a lab operator, I want to search the logs of all lab services in one place, so that I can trace a failure across services without logging into each one.
- As a lab operator, I want to filter logs by service name and time range, so that I can narrow an incident to the relevant window.
- As a lab operator, I want the host's own logs next to the container logs, so that host-level causes (e.g. Docker daemon, kernel, OOM kills) are visible during an investigation.
- As a lab operator, I want one documented retention setting with bounded disk usage, so that logging never fills the host disk.
- As a service author, I want a new service's logs to be collected with no or minimal change to the service, so that adding a service does not mean wiring up logging by hand.
- As a lab operator, I want log collection to survive container recreation and restarts, so that there are no silent gaps after redeploys.
- As a lab operator, I want the log store accessible only to authorized users over TLS, so that sensitive log content is not exposed on the LAN.

## Functional requirements
- FR-1: A log aggregation capability runs as Docker Compose service(s) started by the top-level `docker compose up -d` (clean clone plus documented bootstrap), defined under `infra/<service>/` and included from `compose.yaml`.
- FR-2: Logs of every running Compose service in the lab are collected automatically, without per-service shipping configuration beyond what the existing Docker logging setup already provides. Services added later are picked up without editing the collector's config per service.
- FR-3: Collection works with the Docker logging setup the lab already uses (per-container log driver config with rotation, as required for every service by the constitution). Changes to existing services' logging config are minimal and, if any are needed, are listed explicitly in the plan.
- FR-4: Host logs (at least the Docker daemon and kernel/system messages) are collected into the same store, distinguishable from container logs.
- FR-5: Each log entry carries labels/fields sufficient to filter by at least Compose service name, container name, and timestamp, and to distinguish host from container sources.
- FR-6: Logs can be queried and browsed by search text, service name and time range through a user-facing interface and through a documented command-line/API query usable in smoke checks.
- FR-7: Retention is controlled by a single documented configuration value (time-based, size-based, or both, as the plan decides) with a documented default; data older than the limit is removed automatically. Disk usage of the log store is bounded by that configuration.
- FR-8: Ingestion continues when a service container is recreated or restarted (new container ID, same service): lines logged after recreation appear in the store without operator action. Short collector or store restarts must not cause permanent loss of logs written while they were down, as long as the source container logs have not rotated them away.
- FR-9: All endpoints of the capability (user interface, query API, ingestion endpoints that cross a network boundary) use TLS with certificates issued by the lab CA via ACME (spec 001) and are reachable under names in `lab.internal` resolved by the lab DNS (spec 002). No `-k` or skipped verification anywhere in docs, scripts or CI.
- FR-10: Access to the log store is restricted: it is not reachable anonymously from the LAN. The mechanism is credential-based for now, with credentials supplied via Docker secrets / git-ignored `.env` and committed `*.example` placeholders, and the design allows putting it behind SSO later without redesign.
- FR-11: All configuration lives in git as config-as-code; no clicking in a UI is required to reach the working state (datasources, dashboards or views needed by the acceptance criteria are provisioned from files).
- FR-12: A README section documents: what is collected, how to search and filter (with example queries), the retention setting and how to change it, how to add or exclude a service, how host logs are collected, and troubleshooting.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): No secrets in git; only `*.example` for credentials and host-specific input. No log endpoint is exposed beyond the LAN, and none is exposed without TLS and authentication.
- NFR-2 (security): The collector gets the minimum host access needed to read container and host logs; any privileged mode, host-path mount or Docker socket access is called out and justified in the plan.
- NFR-3 (availability): Every service has a healthcheck, restart policy, resource-sane limits, a log driver config and a pinned image version (tag, ideally digest), never `latest`, per the constitution.
- NFR-4 (observability): The capability's own components are observable: their logs are collected by itself or remain readable via the container log driver, and health status is visible through `docker compose ps`. Exposing metrics for later scraping is desirable if the chosen tool supports it.
- NFR-5 (efficiency): Idle and steady-state resource use suits a single home server (target values to be set by the plan from research).
- NFR-6 (reproducibility): A clean clone plus the documented bootstrap yields a working setup with no undocumented manual steps; it works offline once images are pulled.
- NFR-7 (licensing): Components are open source and self-hosted; no cloud services or SaaS accounts.

## Acceptance criteria (testable)
- AC-1: After `docker compose up -d` on a clean clone (plus documented bootstrap), all components of the capability report `healthy` (`docker compose ps` / `docker inspect`).
- AC-2: A marker line (unique string generated by the test) written to stdout by the sample service (or a throwaway test container) is found by a query against the log store within a bounded time (smoke check polls with a timeout and fails if not found).
- AC-3: A query filtered by Compose service name returns the marker line and does not return lines from other services; a query with a time range that excludes the marker's timestamp does not return it (smoke check).
- AC-4: Logs from at least two different Compose services (for example the CA and the sample service) are returned by queries against the same store (smoke check).
- AC-5: A host-originated entry (for example a message written to the host's system log by the test, where the runner permits it) is found and is distinguishable from container-sourced entries; where CI cannot do this, a documented manual check exists and the README states the check.
- AC-6: Retention is a single documented value: the README names it and the config file shows it, and a smoke or nightly check with a deliberately short retention shows an old marker line is no longer returned after the retention period (the check may run in the nightly hook if too slow for per-PR smoke).
- AC-7: Disk usage is bounded: the documented retention/size settings are present in config and the README states the resulting upper bound or how to compute it (CI checks the setting exists and the documentation heading exists).
- AC-8: After `docker compose up -d --force-recreate <sample service>`, a new marker line from the recreated container is found in the store (smoke check), and lines logged before recreation are still queryable.
- AC-9: After restarting the collector (and separately the store), lines written by a service while it was down are present in the store once it is back (smoke check), provided they were still within the container log rotation window.
- AC-10: Every endpoint is served over HTTPS with a certificate that validates against the lab root CA: `curl --cacert <root.crt> https://<log-ui-name>.lab.internal/...` succeeds, and the same request without the CA is rejected; certificates are obtained via ACME (smoke check; no `-k` anywhere, verified by a grep check in CI).
- AC-11: An unauthenticated request to the query API and UI is rejected (HTTP 401/403 or equivalent), and an authenticated request using the documented secret-supplied credentials succeeds (smoke check).
- AC-12: `docker compose config` and CI lint verify healthcheck, restart policy, log driver config and pinned image version (no `latest`) for every new service; `gitleaks` passes; `git ls-files` contains credentials only as `*.example` files.
- AC-13: Provisioning is from files: on a clean volume, after bootstrap, the documented search/filter view works without any manual UI step (smoke check queries through the provisioned datasource/view where applicable).
- AC-14: The README contains sections for what is collected, searching/filtering, retention, adding or excluding a service, host logs and troubleshooting (CI check that headings exist).
- AC-15: With the lab DNS (spec 002) in place, the log UI name resolves to the lab host from a LAN client, and a client with no internet access can still search logs (smoke check; manual check from a real LAN device documented).

## Out of scope
- Application tracing and metrics collection (metrics are a separate capability).
- SIEM-style analytics, detection rules and alerting on log content.
- Shipping logs off the LAN or to any cloud service.
- Implementing SSO itself; only keeping the design compatible with adding it later.
- Collecting logs from other hosts or from devices other than the single lab host.
- Long-term archival or backup of logs beyond the configured retention.

## NEEDS CLARIFICATION
- Spec numbering: this spec takes `005` (the tool decision for issue #41); a human should confirm at merge that it does not collide with other open spec PRs.
- Scope of "host logs": is the Docker daemon plus kernel/system journal enough, or should other host files (e.g. auth logs) be included? The spec assumes the former.
- Default retention value and disk budget: no figure was given. Is a default such as 7 or 14 days acceptable, and what maximum share of host disk may the store use? The plan can propose values if the owner has no preference.
- Access control for now: is a single shared credential (or a few) acceptable until SSO exists, or must individual accounts be supported from the start?
- Host access: collecting host and container logs normally needs read access to Docker's log directory and the host journal. Is a read-only host-path mount for the collector acceptable at runtime (distinct from the rule limiting agents' verification runs)? The plan must justify the exact access.
- Dependency status: this spec relies on the DNS capability (spec 002, plan PR #47 still open) and on the CA (spec 001, implemented). Is it acceptable to specify now and have implementation wait for 002 to land?
