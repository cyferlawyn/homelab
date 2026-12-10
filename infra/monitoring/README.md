# Monitoring (spec 004)

Prometheus, Alertmanager and Mailpit (local alert receiver and test sink), plus `mon-tls`, a Caddy that obtains
per-name certificates from the lab CA for the machine endpoints. This is the core stack (task T4); exporters,
tests and the full documentation follow in later tasks of `specs/004-metrics-alerting/tasks.md`.

## Bootstrap
1. `scripts/monitoring-render.sh` writes the git-ignored `infra/monitoring/rendered/` (rules, scrape files, Alertmanager
   config) from `.env` (defaults in `.env.example`). `scripts/ci/bootstrap.sh` runs it in CI.
2. `scripts/ingress-render.sh` (spec 003) picks up `infra/monitoring/ingress.caddy`; `docker compose up -d --wait`.
3. UIs, verified against the lab root: `https://prometheus.lab.internal`, `https://alertmanager.lab.internal`,
   `https://mailpit.lab.internal` (through the ingress and lab DNS). They are unauthenticated: anyone who can reach
   the ingress on the LAN can use them (accepted for the LAN-only lab).

## Services
| Service | Role | Networks |
|---------|------|----------|
| `prometheus` | TSDB, scrapes, rules. No lifecycle/admin API; reload with `scripts/monitoring-reload.sh` (SIGHUP) | `lab-mon`, `lab-pki`, `lab-backend` |
| `alertmanager` | Routes alerts to Mailpit over SMTP STARTTLS (verified against the lab root) | `lab-mon`, `lab-backend` |
| `mailpit` | SMTP sink, UI and API; message cap 500 | `lab-mon`, `lab-backend` |
| `mon-tls` | ACME client and TLS front for the `*.mon.lab.internal` names (alertmanager, mailpit, node, telegraf, blackbox) | `lab-mon`, `lab-pki` |
| `node-exporter` | Host metrics; host network, listens on the `lab-mon` gateway (`MON_NODE_ADDR`) only | host |
| `telegraf` | Per-container metrics (Docker input), `/metrics` only | `lab-mon` |
| `blackbox` | HTTPS probes (CA health, certificate expiry, sample and hello) verified against the lab root | `lab-mon`, `lab-pki` |

All networks are `internal: true`, no host ports are published, containers are `read_only` with `cap_drop: [ALL]`.
Plaintext hops, all inside internal networks: ingress to the UIs (`lab-backend`), `mon-tls` to its component (`lab-mon`)
and Prometheus to `step-ca:9100` (`lab-pki`).

Documented exceptions (NFR-3):
- `node-exporter` uses the host network namespace and a read-only `/` mount (`--path.rootfs=/host`) for host NIC and
  per-filesystem disk metrics. It is reachable from `lab-mon` and from non-internal containers on the same host, not from
  outside the host. Set `MON_NODE_ADDR` to the gateway (first address) of `MON_NET_SUBNET`.
- `telegraf` mounts the Docker socket read-only. That does not restrict the API (root-equivalent on the host); it is
  accepted because Telegraf is non-root (`user: 100:101` plus the socket's group `DOCKER_SOCK_GID`), `read_only`,
  `cap_drop: [ALL]`, only on `lab-mon`, and `mon-tls` proxies `/metrics` only. On Linux set
  `DOCKER_SOCK_GID=$(stat -c %g /var/run/docker.sock)` in `.env`.

## Scrape sources
Monitoring's own endpoints are in `prometheus.yml`. Every other service ships `infra/<service>/monitoring.yml`
(`step-ca` for the CA metrics and the `ca` probe, `pki-sample` and `hello` for certificate probes). Those files
must verify TLS with `tls_config.ca_file`; `scripts/monitoring-render.sh` rejects anything else.

## Retention
`METRICS_RETENTION_DAYS` (default 15) sets `--storage.tsdb.retention.time`; a fixed ceiling `--storage.tsdb.retention.size=10GB`
(edit `compose.yaml` to change it) applies as well, so the TSDB uses at most about 10 GB.

## Mailpit certificate renewal
Mailpit reads its SMTP certificate from the `mon-tls-data` volume and cannot reload it. After a renewal (Caddy renews
about every 20 days for 30-day leaves) run `scripts/monitoring-reload.sh`: it restarts `mailpit` when the certificate is newer
than the container. Until then the old certificate is served until it expires.

## Troubleshooting
- `mailpit` exits at start with `TLS certificate not found`: `mon-tls` has not issued the certificate yet; the
  `depends_on` healthcheck normally prevents this. Check `docker compose logs mon-tls`.
- Prometheus has no rules, or Alertmanager exits for a missing config: run `scripts/monitoring-render.sh` before
  `docker compose up` (the rendered directory is bind-mounted; bootstrap does this in CI).
