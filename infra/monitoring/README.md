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
| `mon-tls` | ACME client and TLS front for `alertmanager.mon.lab.internal` and `mailpit.mon.lab.internal` | `lab-mon`, `lab-pki` |

All networks are `internal: true`, no host ports are published, containers are `read_only` with `cap_drop: [ALL]`.
Plaintext hops, all inside internal networks: ingress to the UIs (`lab-backend`) and `mon-tls` to its component (`lab-mon`).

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
