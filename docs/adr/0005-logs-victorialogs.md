# ADR 0005: VictoriaLogs as the log store, Docker-API collector, TLS via the ingress
Status: Proposed (tool choice accepted with research 005; topology proposed in plan 005)   ·   Date: 2026-12-10   ·   Spec: [005](../../specs/005-log-aggregation/spec.md)

## Context
Spec 005 needs one searchable store for all container and host logs, bounded retention (7 days default, 1 GB cap), survival of container recreation and restarts, TLS from the lab CA, credential-based access that can later sit behind SSO, and config-as-code, with no change to existing services' log driver config.

## Decision
1. **VictoriaLogs v1.55.0** (open-source image) as store, query API and UI. Research 005 scored it 4.30 vs Loki stack 3.60, OpenObserve 3.00, Graylog Open 2.45.
2. **Collector: Grafana Alloy v1.22.1**, reading containers via the Docker API (read-only socket mount) and the host journal via read-only mounts, pushing to VictoriaLogs' Loki-compatible endpoint. Confirmed or replaced (Vector `file`/`journald`; fallback Loki + Alloy + Grafana) by the T1 spike.
3. **TLS** is terminated by the spec 003 ingress at `logs.lab.internal`; no ACME sidecar. The ingress→store and collector→store hops are plain HTTP on internal Docker networks and carry Basic Auth.
4. **Auth:** VictoriaLogs' built-in Basic Auth with the password in a Docker secret; SSO later via ingress `forward_auth`.
5. **Retention:** `LOGS_RETENTION` (default 7d) plus `LOGS_MAX_DISK` (default 1GiB).
6. Existing services' logging config stays unchanged; excluding a service is a `logs.exclude=true` label.

## Consequences
- + Two containers, one store with native time and size retention, built-in UI, nothing to provision.
- + Standard ingest formats keep an exit to Loki cheap; logs are short-lived.
- − Docker socket (read-only mount, root-equivalent) on the collector unless the Vector alternative passes.
- − Unverified points (journal in the Alloy image, recreation handling, low size cap, AC-6 mechanism) are proven in T1; failures go back as spec/plan amendments, not silently.
- − Two internal plaintext hops, documented as in specs 003/004.

## Alternatives
Loki + Alloy + Grafana, Graylog Open, OpenObserve, Vector `docker_logs` (stateless), Docker journald/gelf drivers, socket proxy – see research 005 and plan 005.
