# homelab
Docker Compose based Home Lab, built by an agentic, spec-driven software factory (Claude Code + GitHub Actions).
See [docs/factory.md](docs/factory.md) and [CLAUDE.md](CLAUDE.md).

## Quick start

```sh
cp .env.example .env              # adjust lifetimes, hostnames, PKI_OFFLINE_DIR, LAB_HOST_IPV4 and the bind addresses
scripts/pki-bootstrap.sh          # one-off: creates root + intermediate (root key goes to PKI_OFFLINE_DIR, outside the repo)
scripts/dns-render.sh             # renders infra/coredns/records.txt into the DNS zone (set LAB_HOST_IPV4 in .env first)
scripts/ingress-render.sh         # renders ingress routes and DNS aliases (rerun when routes change)
scripts/monitoring-render.sh      # renders Prometheus scrape files, alert rules and the Alertmanager config
scripts/logs-bootstrap.sh         # creates the log store password (git-ignored secret) and sets DOCKER_GID in .env
docker compose up -d --wait
```

Optional end-to-end checks, one per capability: `scripts/pki-smoke.sh`, `scripts/dns-smoke.sh`, `scripts/ingress-smoke.sh`,
`scripts/monitoring-smoke.sh`, `scripts/logs-smoke.sh` (the last one can be rerun per part, see `--list`).
`scripts/ci/bootstrap.sh` and `scripts/ci/smoke.sh` are what CI runs.

`pki/` and the root key directory are generated per clone and git-ignored. Move the root key directory to offline storage after bootstrap.
Secrets (`.env`, `infra/logs/secrets/logs_password`, `pki/secrets/`) are never committed; only `*.example` files are.

## Capabilities

| Spec | Capability | Docs |
|------|------------|------|
| [001](specs/001-internal-ca/spec.md) | Internal CA (step-ca, ACME) and sample HTTPS service | [step-ca](infra/step-ca/README.md), [pki-sample](infra/pki-sample/README.md) |
| [002](specs/002-local-dns/spec.md) | Local DNS for `*.lab.internal` (CoreDNS) | [coredns](infra/coredns/README.md) |
| [003](specs/003-reverse-proxy/spec.md) | TLS reverse proxy ingress for `<name>.lab.internal` (Caddy) | [ingress](infra/ingress/README.md), [hello](infra/hello/README.md) |
| [004](specs/004-metrics-alerting/spec.md) | Metrics and alerting (Prometheus, Alertmanager, node-exporter, Telegraf, blackbox, Mailpit as alert sink) | [monitoring](infra/monitoring/README.md) |
| [005](specs/005-log-aggregation/spec.md) | Centralized log aggregation (VictoriaLogs store and UI, Grafana Alloy collector for containers and the host journal) | [logs](infra/logs/README.md) |

Spec [011](specs/011-healthy-lab-hygiene/spec.md) keeps a healthy lab quiet and clean: no false certificate or container alerts, no stopped container after `docker compose up -d --wait` (see [step-ca](infra/step-ca/README.md#database-volume) and [monitoring](infra/monitoring/README.md#one-shot-services)); `scripts/hygiene-smoke.sh` and `scripts/hygiene-test-upgrade.sh` check it.

Planned, not yet implemented: [006](specs/006-dashboards/spec.md) dashboards for metrics and logs (Grafana).

## Web endpoints

All served over HTTPS by the ingress with certificates from the lab CA, resolved by the lab DNS (`LAB_HOST_IPV4`):

| Name | What | Access |
|------|------|--------|
| `hello.lab.internal` | Sample backend | open |
| `prometheus.lab.internal`, `alertmanager.lab.internal`, `mailpit.lab.internal` | Monitoring UIs | open on the LAN (no SSO yet) |
| `logs.lab.internal` | Log UI (`/select/vmui/`) and LogsQL API | Basic Auth, user `LOGS_USER`, password in `infra/logs/secrets/logs_password` |

To trust the lab root on a client device, see [Trust the lab root](infra/step-ca/README.md#trust-the-lab-root).

Component versions: [docs/stack.md](docs/stack.md).
