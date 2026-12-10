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
| Prometheus (`quay.io/prometheus/prometheus`) | Metrics store, scraping, rule evaluation | v3.16.0 | [004](../specs/004-metrics-alerting/spec.md) | Digest `sha256:9332054523223e2ddc18d8101799d54a4a8d823b030c53216f063a6c117773cd`; ADR [0004](adr/0004-metrics-prometheus-alertmanager.md); retention `METRICS_RETENTION_DAYS` |
| Alertmanager (`quay.io/prometheus/alertmanager`) | Alert routing and dedup | v0.35.1 | [004](../specs/004-metrics-alerting/spec.md) | Digest `sha256:03d4e362b9948eee910802ddac55f9175b320862a2de1fdef5206c3213875a09`; emails to Mailpit |
| node_exporter (`quay.io/prometheus/node-exporter`) | Host metrics | v1.13.1 | [004](../specs/004-metrics-alerting/spec.md) | Digest `sha256:011e2d12c5bff759b90804bda642664775d7b4b127bf5148539bb82d3f590bb7`; host network / read-only `/` (documented exception) |
| Telegraf (`telegraf`) | Per-container metrics (Docker input, Prometheus output); replaces cAdvisor, which fails on Docker Desktop/WSL2 | 1.40.4-alpine | [004](../specs/004-metrics-alerting/spec.md) | Digest `sha256:cf86d98a43dc341ef551f0ed9e7d0e77363ef8be1de2fb6de4fb4103fb415da1` (confirmed equal to the `1.40.4-alpine` tag in T5); read-only Docker socket (documented exception), non-root |
| blackbox_exporter (`quay.io/prometheus/blackbox-exporter`) | HTTPS probes, certificate expiry | v0.30.0 | [004](../specs/004-metrics-alerting/spec.md) | Digest `sha256:d3ba6493692667093eba46635d7ab4ea31bc462825572990faac0bb824bdbd95` |
| Mailpit (`axllent/mailpit`) | Local alert receiver and test sink (SMTP, UI, API) | v1.34.1 | [004](../specs/004-metrics-alerting/spec.md) | Digest `sha256:1c0beb8db617aa61841cfcbb166529a6c246f606059038e3b0bf08d609fbfb3d`; SMTP STARTTLS uses the `mailpit.mon.lab.internal` certificate, restarted by `scripts/monitoring-reload.sh` after renewal |
| VictoriaLogs (`victoriametrics/victoria-logs`) | Log store, query API (LogsQL) and UI; retention + size cap | v1.55.0 | [005](../specs/005-log-aggregation/spec.md) | Digest in plan 005; ADR [0005](adr/0005-logs-victorialogs.md); Basic Auth, TLS via the ingress; `LOGS_RETENTION`, `LOGS_MAX_DISK` |
| Grafana Alloy (`grafana/alloy`) | Log collector: Docker API + host journal, pushes to VictoriaLogs | v1.22.1 | [005](../specs/005-log-aggregation/spec.md) | Digest in plan 005; confirmed by the T1 spike (alternative Vector 0.59.0-alpine); read-only Docker socket (documented exception) |
| Caddy (`caddy`) as `mon-tls` | ACME client and TLS front for monitoring machine endpoints | 2.11.9-alpine | [004](../specs/004-metrics-alerting/spec.md) | Same digest as the 001/003 pins |
