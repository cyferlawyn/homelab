# Stack inventory

Living list of components chosen for the lab. The Architect updates it in each plan PR; the Researcher reads it so new tools fit what is already here.

| Component | Purpose | Version | Spec | Notes |
|-----------|---------|---------|------|-------|
| step-ca (`smallstep/step-ca`) | Internal CA (online intermediate, ACME) | 0.30.2 | [001](../specs/001-internal-ca/spec.md) | Pinned by digest in plan; ADR [0001](adr/0001-internal-ca-step-ca.md); ACME provisioner only |
| step-cli (`smallstep/step-cli`) | One-shot PKI bootstrap, rotation, manual issuance | 0.31.0 | [001](../specs/001-internal-ca/spec.md) | Not a long-running service |
| Caddy (`caddy`) | Sample ACME client / HTTPS server | 2.11.9-alpine | [001](../specs/001-internal-ca/spec.md) | Client role only; reusable pattern for later services |
| Caddy (`caddy`) as `ingress` | LAN-only TLS reverse proxy for `<name>.lab.internal`; per-service route files; per-name ACME (http-01) from step-ca | 2.11.9-alpine | [003](../specs/003-reverse-proxy/spec.md) | Same digest as the 001 sample; ADR [0003](adr/0003-ingress-caddy.md); also runs the `hello` sample backend (`hello.lab.internal`) |
| curl (`curlimages/curl`) | Throw-away CI test client (`curl --cacert`) | 8.20.0 (digest-pinned in `scripts/ingress-smoke.sh`) | [003](../specs/003-reverse-proxy/spec.md) | Not a compose service |
| CoreDNS (`coredns/coredns`) | LAN DNS: authoritative `lab.internal`, optional forwarding | 1.15.0 | [002](../specs/002-local-dns/spec.md) | Digest-pinned in plan; local image on busybox for the healthcheck; ADR [0002](adr/0002-local-dns-coredns.md) |
| BusyBox (`busybox`) | Shell/`nslookup` base of the CoreDNS image and CI test clients | 1.37.0 | [002](../specs/002-local-dns/spec.md) | Pinned by digest in plan |
| Prometheus (`quay.io/prometheus/prometheus`) | Metrics store, scraping, rule evaluation | v3.16.0 | [004](../specs/004-metrics-alerting/spec.md) | Digest set in plan 004 T1; ADR [0004](adr/0004-metrics-prometheus-alertmanager.md); retention `METRICS_RETENTION_DAYS` |
| Alertmanager (`quay.io/prometheus/alertmanager`) | Alert routing and dedup | v0.35.1 | [004](../specs/004-metrics-alerting/spec.md) | Digest set in plan 004 T1; emails to Mailpit |
| node_exporter (`quay.io/prometheus/node-exporter`) | Host metrics | v1.13.1 | [004](../specs/004-metrics-alerting/spec.md) | Digest set in plan 004 T1; host network / read-only `/` (documented exception) |
| cAdvisor (`ghcr.io/google/cadvisor`) | Per-container metrics | v0.61.1 | [004](../specs/004-metrics-alerting/spec.md) | Digest set in plan 004 T1; read-only Docker socket only if needed (documented exception) |
| blackbox_exporter (`quay.io/prometheus/blackbox-exporter`) | HTTPS probes, certificate expiry | v0.30.0 | [004](../specs/004-metrics-alerting/spec.md) | Digest set in plan 004 T1 |
| Mailpit (`axllent/mailpit`) | Local alert receiver and test sink (SMTP, UI, API) | v1.34.1 | [004](../specs/004-metrics-alerting/spec.md) | Digest set in plan 004 T1 |
| VictoriaLogs (`victoriametrics/victoria-logs`) | Log store, query API (LogsQL) and UI; retention + size cap | v1.55.0 | [005](../specs/005-log-aggregation/spec.md) | Digest in plan 005; ADR [0005](adr/0005-logs-victorialogs.md); Basic Auth, TLS via the ingress; `LOGS_RETENTION`, `LOGS_MAX_DISK` |
| Grafana Alloy (`grafana/alloy`) | Log collector: Docker API + host journal, pushes to VictoriaLogs | v1.22.1 | [005](../specs/005-log-aggregation/spec.md) | Digest in plan 005; confirmed by the T1 spike (alternative Vector 0.59.0-alpine); read-only Docker socket (documented exception) |
| Caddy (`caddy`) as `mon-tls` | ACME client and TLS front for monitoring machine endpoints | 2.11.9-alpine | [004](../specs/004-metrics-alerting/spec.md) | Same digest as the 001/003 pins |
