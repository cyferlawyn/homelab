# ADR 0004: Prometheus + Alertmanager + Mailpit, per-service scrape files, Caddy TLS fronts
Status: Proposed (tool choice accepted with research 004; topology proposed in plan 004)   ·   Date: 2026-12-09   ·   Spec: [004](../../specs/004-metrics-alerting/spec.md)

## Context
Spec 004 needs host, container and certificate metrics, bounded retention, version-controlled alert rules, a LAN-only local alert receiver, TLS from the lab CA, discovery without a central list and no Docker socket in externally reachable services.

## Decision
1. **Prometheus v3.16.0 + Alertmanager v0.35.1**, with node-exporter, Telegraf (Docker input, instead of cAdvisor which does not work on Docker Desktop/WSL2; PR #106) and blackbox-exporter. Research 004 scored it 4.75 vs VictoriaMetrics 3.85 and Netdata 2.60.
2. **Mailpit** is the local alert receiver and test sink (owner decision, PR #77). Alertmanager sends email to it.
3. **Per-service scrape-config files** (`infra/<service>/monitoring.yml`), rendered into a git-ignored directory loaded via `scrape_config_files`. No Docker socket in Prometheus.
4. **TLS:** human UIs through the spec 003 ingress (owner decision); machine endpoints through a dedicated stock-Caddy `mon-tls` with per-name ACME certificates, because no component speaks ACME. Plaintext hops stay inside internal networks and are documented.
5. **Retention:** one knob `METRICS_RETENTION_DAYS` (default 15) plus a fixed 10 GB size ceiling in compose.
6. **Rules are templates** rendered with `.env` thresholds; promtool tests run on the rendered output.
7. **NFR-3 exceptions** (documented, nothing privileged): read-only Docker socket on Telegraf (root-equivalent on the host despite the read-only mount; non-root, read-only filesystem, internal network, `/metrics` only), host network and read-only `/` for node-exporter. T1 measured that no socket-less source gives per-service container metrics. The node-exporter listener on the `lab-mon` gateway is reachable from other non-internal containers on the host (FR-12 note).
8. **FR-12:** unauthenticated UIs on the LAN-only ingress are accepted until the SSO capability.

## Consequences
- + Hard disk cap and rule unit tests exist; adding a service is one file plus a SIGHUP.
- + Exit to VictoriaMetrics is mostly an image swap (same scrape and rule formats).
- − Seven containers; several unverified points (node-exporter host network, Mailpit SMTP TLS, step-ca metrics) are proven by the T1 spike; fallbacks go back to the spec as deviations, not silently.
- − `*.mon.lab.internal` names live in Docker DNS, not the lab DNS.

## Alternatives
VictoriaMetrics, Netdata, ntfy, exporter-native TLS, `docker_sd_configs` – see research 004 and plan 004.
