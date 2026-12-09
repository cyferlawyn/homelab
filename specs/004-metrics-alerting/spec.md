# Spec 004: Metrics collection and alerting for the lab
Status: Draft   ·   Issue: #40   ·   Needs research: yes

## Problem / Motivation
The lab has no view of how its services and host are doing. Failures (a service stopped, a certificate close to expiry, a full disk) are found only when something breaks and has to be debugged blind. The lab needs one place that collects metrics from the host and the Compose services, keeps them for a bounded and configurable time, and raises alerts for the failures that matter. It also fulfils the wish for CA metrics from spec 001 (NFR-4). Everything must stay LAN-only, use TLS with certificates from the lab CA (spec 001), use the lab names from spec 002, and work offline once images are pulled.

## User stories
- As a lab operator, I want host and container metrics collected and queryable, so that I can see resource use and history when diagnosing a problem.
- As a lab operator, I want to be alerted when a service goes down, so that I notice before users do.
- As a lab operator, I want to be alerted when a certificate is nearing expiry or fails to renew, so that renewal problems are fixed before an outage.
- As a lab operator, I want to be alerted when a disk is filling up, so that I can act before services fail.
- As a lab operator, I want the CA's health and certificate-expiry information visible as metrics, so that spec 001's observability wish is met.
- As a service author, I want my new service to become monitored by adding configuration next to the service, so that I do not edit a central list for every container where avoidable.
- As a lab operator, I want retention and disk usage of stored metrics to be one documented, bounded setting, so that monitoring never fills the host.
- As a lab operator, I want alerts delivered on the LAN without any external service, so that monitoring works offline.
- As a lab operator, I want monitoring configuration and alert rules versioned in git, so that changes are reviewed and reproducible.

## Functional requirements
- FR-1: The metrics and alerting capability runs as Docker Compose service(s) started by the top-level `docker compose up -d` (from a clean clone plus documented bootstrap).
- FR-2: Host metrics (at least CPU, memory, disk space per filesystem, network) are collected and queryable.
- FR-3: Per-container metrics (at least CPU, memory, up/restart state per Compose service) are collected and queryable.
- FR-4: The CA's health and its own metrics (spec 001 NFR-4) are collected. In addition, the remaining validity (time to expiry) of certificates served by lab TLS endpoints is observable as a metric. Which endpoints are covered is set by configuration, not code.
- FR-5: Metrics are stored with a retention period and/or size limit set by a single documented configuration value; storage cannot grow without bound.
- FR-6: Alert rules are defined in version-controlled files, and at least the following ship by default:
  - service down: a monitored target or container is not up for longer than a configurable time;
  - certificate expiry: a certificate is within its renewal window (renewal should have happened by then, so this signals failed renewal) or close to expiry; thresholds are configurable;
  - disk filling: a filesystem is above a configurable usage threshold, or is predicted to fill within a configurable horizon.
- FR-7: Alerts are delivered through at least one channel that works on a LAN with no external service or account. The channel is chosen by research, is configurable, and is testable without sending anything outside the LAN.
- FR-8: Currently firing alerts can be listed with a documented command or URL.
- FR-9: Adding a new Compose service to monitoring is done through configuration kept with that service (or equivalent discovery by labels/metadata), without editing a central target list, wherever the chosen tool makes this possible. Where it does not, the exception is documented.
- FR-10: All monitoring endpoints that humans or other services use (query UI/API, alert endpoint, exposed scrape endpoints) are served over TLS with certificates issued by the lab CA via ACME, and clients/scrapers verify them against the lab root. Names are `*.lab.internal` and resolve through the lab DNS (spec 002).
- FR-11: The capability needs no internet access at runtime: no cloud service, SaaS account or external notification service is required.
- FR-12: Monitoring endpoints are reachable from the LAN only and expose the minimum surface needed. Unauthenticated access is acceptable only on the LAN-only listener, and the decision is documented. (Centralised authentication is a later capability.)
- FR-13: Secrets (e.g. notification credentials, if the chosen channel needs any) are provided via Docker secrets or git-ignored files, with committed `*.example` placeholders only.
- FR-14: A README section documents operation: what is collected, how to add a service, how to add or tune an alert, how to change retention, how to configure the alert channel, how to run the documented tests, and troubleshooting.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): No `-k`, skipped verification or `insecure` TLS option is used anywhere in the monitoring path (scraping, alert delivery, healthchecks, smoke checks).
- NFR-2 (security): No secret or real LAN address is committed; host-specific input comes from git-ignored config with `*.example` files.
- NFR-3 (security): No privileged containers, and the Docker socket is not mounted into any externally reachable service. Host-level access that is unavoidable (e.g. read-only host paths for host metrics) is minimal, read-only where possible, and documented with the reason.
- NFR-4 (availability): Every service has a healthcheck, restart policy, log driver config and a pinned image version (tag, ideally digest), per the constitution.
- NFR-5 (resources): Defaults suit a single homelab host; resource limits or sane defaults are set and documented, and disk use for stored metrics is bounded (FR-5).
- NFR-6 (observability): The monitoring stack monitors itself: one of its own components being down, or alert delivery failing, is visible (at least a metric and a rule).
- NFR-7 (reproducibility): Configuration, rules and provisioning are config-as-code in git; a clean clone plus documented bootstrap yields a working setup with no manual UI steps.
- NFR-8 (maintainability): Alert thresholds and timings are configurable values with documented defaults.
- NFR-9 (durability): Stored metrics persist across container restarts and `docker compose down`/`up`.

## Acceptance criteria (testable)
- AC-1: After `docker compose up -d` on a clean clone (plus documented bootstrap), all monitoring services report `healthy` (`docker compose ps` / `docker inspect`).
- AC-2: A smoke check queries the metrics store over HTTPS, verified against the lab root (no `-k`), and a known host metric and a known container metric each return at least one sample.
- AC-3: A smoke check shows a CA health/own metric returns data, and a certificate time-to-expiry metric exists for at least the CA and the sample service endpoints.
- AC-4: A documented, scripted test brings a certificate inside the alert threshold (e.g. short-lived test certificate or lowered threshold) and shows the certificate alert reaches firing state and is delivered through the configured channel.
- AC-5: A documented, scripted test stops a monitored service (e.g. the sample service) and shows the service-down alert fires within the configured time plus one evaluation interval, is delivered, and resolves after the service is started again.
- AC-6: A rule unit test (synthetic data) or scripted test shows the disk-filling alert fires when the threshold condition is simulated, without filling a real disk.
- AC-7: Retention is controlled by exactly one documented configuration value; changing it changes the effective retention/size limit (checked via the store's reported configuration or flags), and the README names it.
- AC-8: Storage is bounded: with default configuration the README states the maximum disk use, and the limit is enforced (checked via `docker compose config` or the store's reported settings).
- AC-9: Adding a service to monitoring needs only configuration located with that service, shown by a smoke check that a throwaway service becomes a monitored target without editing a central list (or the documented exception per FR-9).
- AC-10: Alert delivery works LAN-only: the test run works with the monitoring containers on a network without external egress, and a test alert is received by a local receiver (e.g. a local test sink) over the configured channel.
- AC-11: No TLS verification is skipped: a CI scan finds no `-k`, `--insecure`, `insecure_skip_verify` or equivalent in monitoring configs and scripts, and scraping TLS endpoints succeeds with the lab root as trust anchor.
- AC-12: Monitoring endpoints presented to the LAN serve certificates chaining leaf → intermediate → lab root (`openssl s_client -verify_return_error -CAfile <root.crt>` exits 0) and are reachable by their `*.lab.internal` names.
- AC-13: A documented test stops one of the monitoring stack's own components (or breaks alert delivery) and shows it is detected per NFR-6.
- AC-14: After `docker compose down && docker compose up -d`, previously stored samples are still queryable.
- AC-15: Config and rule files pass the tool's own validator in CI and `yamllint`; rules load without error at startup.
- AC-16: `gitleaks` passes and `git ls-files` contains no secret; only `*.example` files exist for secret inputs.
- AC-17: Every monitoring service has healthcheck, restart policy, log driver config and pinned image version, and none is privileged or mounts the Docker socket (verified by `docker compose config` + CI lint), except exceptions documented in the plan.
- AC-18: The README has a section for each topic in FR-14 (CI check that each heading exists), and a reviewer follows the "add a service" and "change retention" steps as a documented manual check.

## Out of scope
- Dashboards and visualisation (separate issue).
- Distributed tracing.
- Log collection and log search (separate logging capability).
- Long-term cold storage or off-host backup of metrics.
- Paging services and any external or internet-based notification service.
- Centralised authentication/authorisation for monitoring endpoints (later capability).
- Monitoring devices other than the lab host and its Compose services (e.g. router, other LAN machines).

## NEEDS CLARIFICATION
- Alert channel: the issue leaves it to research (e.g. email to a local relay, or a webhook). Does the owner already run a LAN mail relay or notification endpoint, or should the lab bring its own local receiver? Default if unanswered: research picks a channel needing no external service, and the plan includes a local test receiver.
- Default thresholds: proposed are service down for 2 minutes; certificate warning at the renewal window (about one third of lifetime remaining, i.e. about 10 days for 30-day leaf certificates) and critical at 3 days; disk above 85 % or predicted full within 24 hours; retention 15 days. Does the owner confirm or amend these? Default if unanswered: the proposed values.
- Dependency state: spec 002 (#24, DNS) is approved but not yet implemented. May the plan fall back to Docker network aliases / `/etc/hosts` until DNS lands, or should TLS/name requirements (FR-10, AC-12) wait for it? Default if unanswered: tasks are ordered after the DNS implementation, with the fallback documented.
