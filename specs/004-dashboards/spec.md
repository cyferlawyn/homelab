# Spec 004: Dashboards and visualization for metrics and logs
Status: Draft   ·   Issue: #42   ·   Needs research: yes

## Problem / Motivation
The lab is gaining metrics collection (#40) and centralized logs (#41), but there is no single place to look at them. Without a web UI, an operator must query each store separately, correlate by hand, and cannot see at a glance whether the host, the containers or the lab's own certificates are healthy. Dashboards built by clicking in a UI are lost when the container is recreated and cannot be reviewed, which conflicts with the project rule that everything is reproducible. The lab needs one web UI that shows metrics and logs together, with dashboards, data sources and folders defined as files in git.

## User stories
- As a lab operator, I want one web UI showing metrics and logs side by side, so that I can correlate a spike with the log lines around it without switching tools.
- As a lab operator, I want dashboards for the host, the containers and CA certificate lifetimes ready after `docker compose up`, so that I never build them by hand.
- As a lab operator, I want dashboards, data sources and folders defined in git, so that changes are reviewed and a recreated container restores the identical state.
- As a lab operator, I want to see every lab certificate and when it expires, so that I notice a renewal problem before a service breaks.
- As a lab user, I want to open the UI by name from any LAN device with no certificate warning, so that I need no per-device workarounds.
- As a lab operator, I want local login now and a path to single sign-on later, so that the UI is not open to the LAN and adopting SSO does not require rebuilding it.

## Functional requirements
- FR-1 The capability provides a web UI that can query both the lab's metrics store (#40) and its log store (#41) and show them in the same UI.
- FR-2 Data sources for metrics and logs are defined in configuration files in git and are present on first start with no manual step.
- FR-3 Dashboards and their folders are defined in files in git and loaded automatically at start. A change to a dashboard file in git is reflected in the UI without manual import.
- FR-4 A host dashboard shows host-level metrics (at least CPU, memory, disk and network).
- FR-5 A container dashboard shows per-container metrics (at least CPU, memory and up/restart state).
- FR-6 A certificate dashboard lists the lab's certificates (those issued by the lab CA, spec 001) with their expiry time and remaining lifetime.
- FR-7 Logs are searchable from the same UI, filterable at least by container/service name and by time range.
- FR-8 The UI is reachable only through the lab reverse proxy (#39) at a `<name>.lab.internal` name resolved by the lab DNS (#24).
- FR-9 Access requires authentication. Authentication is local at first (accounts come from configuration and secrets, not from manual UI setup). The design must allow moving behind SSO later without recreating dashboards or data sources.
- FR-10 Git is the source of truth for dashboards: changes made in the UI do not survive recreation of the container. (Whether UI edits are blocked or merely not persisted is open, see NEEDS CLARIFICATION.)
- FR-11 The service has a healthcheck, a restart policy, a log driver configuration and a README section, per the project rules.

## Non-functional requirements (security, availability, observability)
- NFR-1 TLS everywhere: the endpoint clients use presents a certificate issued by the lab CA, and every connection between the UI and its data sources is verified TLS against the lab CA. Verification is never skipped (no `-k`, no "skip verify" setting).
- NFR-2 No secrets in git: admin credentials and any data-source credentials come from Docker secrets or a git-ignored `.env`; only `*.example` placeholders are committed.
- NFR-3 LAN-only: the service is not exposed to the internet and publishes no host ports other than via the reverse proxy.
- NFR-4 Offline: once images are pulled, the stack starts and all dashboards work with no internet access. Nothing is fetched from the internet at runtime.
- NFR-5 Resource-sane: runs on a modest single homelab host, with sensible memory and CPU limits.
- NFR-6 Reproducible: image tags and digests are pinned; a clean clone plus the documented bootstrap brings the capability up.
- NFR-7 The UI's own health is visible via its healthcheck, and its logs reach the central log store (#41).

## Acceptance criteria (testable)
- AC-1 From a client other than the lab host (e.g. a client container on a separate network, or a second LAN device), `curl https://<name>.lab.internal` succeeds when verifying against the lab root CA only, with the name resolved by the lab DNS. Check: smoke script using `--cacert` and a query to the lab DNS.
- AC-2 The rendered Compose config (`docker compose config`) shows no host-published port for the UI service. Check: CI script inspecting the rendered config.
- AC-3 An unauthenticated request to a UI API endpoint (e.g. dashboard search) is rejected, and a request with the provisioned credentials succeeds. Check: smoke script with `curl`.
- AC-4 After first start, the UI's API lists the metrics data source and the log data source, and each reports healthy via the UI's data-source health check. Check: smoke script against the UI's HTTP API.
- AC-5 After first start, the host, container and certificate dashboards exist in their provisioned folder, and their identifiers match the files in git. Check: smoke script listing dashboards via the API.
- AC-6 A metrics query sent through the UI's API returns a recent non-empty sample for host metrics and for container metrics. Check: smoke script via the API's data-source query endpoint.
- AC-7 A log query sent through the UI's API for a known lab service (e.g. the CA) returns at least one recent line. Check: smoke script via the API.
- AC-8 The query behind the certificate dashboard returns an entry for each certificate the lab CA has issued to a running lab service, each with an expiry in the future. Check: smoke script comparing the result with the known set of issued certificates.
- AC-9 After destroying the UI container and its data volume and running `docker compose up -d` again, AC-4 and AC-5 pass with no manual step. Check: scripted in CI.
- AC-10 After editing a dashboard title in a file in git and restarting (or reloading provisioning), the new title appears via the API. Check: scripted edit then API lookup.
- AC-11 A CI check fails when a dashboard, data source or folder definition is invalid or references an undefined data source. Check: validation script over files in git, with a deliberately broken fixture proving it fails.
- AC-12 The provisioned data-source configuration contains no skip-verify/insecure setting, and AC-4 passes. Check: grep in CI plus AC-4.
- AC-13 With outbound internet blocked, AC-4 to AC-7 still pass. Check: run with no egress, or a documented manual step if CI cannot do this.
- AC-14 The service reports healthy via its healthcheck and has a restart policy, log driver configuration and README section; no secrets are tracked in git. Check: existing compose lint and secret-scan checks plus `docker compose ps`.

## Out of scope
- Alert rule authoring beyond what the metrics capability (#40) already covers.
- Per-user or per-team dashboards and fine-grained permissions.
- Public sharing of dashboards or snapshots, and any internet exposure.
- Operating the identity provider or SSO (#43, #44). This spec only requires that the UI can adopt SSO later.
- Collecting and storing metrics (#40) and logs (#41), the reverse proxy (#39), DNS (#24) and the CA (#3). This spec consumes them.

## NEEDS CLARIFICATION
1. **Numbering collision:** open PRs #50 and #51 both use `003`. This spec takes `004`. The maintainer may renumber on merge.
2. **Dependencies still in flight:** #39 and #40 have draft specs; #41 has none yet. The names and TLS endpoints of the metrics and log stores, and how the proxy publishes a name, are unknown until those are Approved. Should this spec stay Draft until then?
3. **Certificate scope (FR-6, AC-8):** only certificates issued to running services, or also the root and intermediate? Should expiry data come from the metrics capability (#40), or may this capability require an additional data source for it? (Tool choice is for research; the scope question is for the maintainer.)
4. **UI edits (FR-10):** blocked entirely, or allowed for exploration but never persisted?
5. **Dashboard content:** are the "at least" metrics in FR-4 and FR-5 enough, or is there a required panel list?
6. **Initial user model (FR-9):** one shared admin account, or a few named local accounts defined in config?
7. **Offline check (AC-13):** can CI run with egress blocked, or should this stay a documented manual step?
