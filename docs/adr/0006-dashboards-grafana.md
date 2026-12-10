# ADR 0006: Grafana OSS as the single dashboard UI, provisioned from git, read-only
Status: Proposed (tool choice accepted with research 006; topology proposed in plan 006)   ·   Date: 2026-12-10   ·   Spec: [006](../../specs/006-dashboards/spec.md)

## Context
Spec 006 needs one web UI over the existing Prometheus (spec 004) and VictoriaLogs (spec 005) stores, with host, container, certificate and log views provisioned from git, read-only in the UI, TLS from the lab CA, credential login now and SSO later, offline once images are pulled, and no changes to the 004/005 services.

## Decision
1. **Grafana OSS 13.3.3** with the **VictoriaLogs data source plugin 0.34.0** baked into a local image (no runtime plugin install). Research 006 scored it 3.90 vs Perses 3.05, OpenObserve 2.10, no new tool 3.00.
2. Data sources and dashboards come from files (`infra/dashboards/provisioning`, `infra/dashboards/dashboards`), `editable: false`, `allowUiUpdates: false`, `disableDeletion: true`. The sqlite volume is disposable.
3. Grafana joins the existing `lab-backend` network and reads `prometheus:9090` and `victorialogs:9428` over plain HTTP (the documented internal hop); the logs Basic Auth password is the existing `logs_password` secret. No edits to 004/005 services.
4. TLS and DNS come from the spec 003 ingress and spec 002 records (`grafana.lab.internal`); `/metrics` is blocked at the ingress.
5. One shared admin credential in a Docker secret; anonymous access and sign-up off. SSO later via Grafana's generic OAuth or auth proxy without touching dashboards.
6. Certificate highlighting uses spec 004's `ALERTS` series so thresholds live only in `.env`; root and intermediate expiry come from the blackbox chain metric or a minimal `cert-metrics` service (T1 decides).

## Consequences
- + One container, mature provisioning and API for smoke checks, fast patch cadence, SSO-capable in OSS.
- + Dashboards are JSON in git; data sources speak PromQL and LogsQL, so exit to Perses stays a re-import of queries.
- − AGPL-3.0 (unmodified use), roughly 500 MB image, frequent advisories (pin plus image-update PRs).
- − Grafana can reach all `lab-backend` members; internal hops are plaintext (as in 003/004/005).
- − Read-only enforcement, plugin signing/offline and the Telegraf label names are proven in the T1 spike; failure goes back as a plan amendment (fallback Perses).

## Alternatives
Perses, OpenObserve, Prometheus/VictoriaLogs UIs only, `GF_INSTALL_PLUGINS` at start, data sources via the ingress, Jsonnet-generated dashboards: see research 006 and plan 006.
