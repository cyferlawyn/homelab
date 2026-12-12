# Monitoring (spec 004)

Prometheus, Alertmanager and Mailpit (local alert receiver and test sink), `mon-tls` (a Caddy that obtains
per-name certificates from the lab CA for the machine endpoints) and the exporters `node-exporter`, `telegraf`
and `blackbox`. Spec: `specs/004-metrics-alerting/`.

## Bootstrap
1. `scripts/monitoring-render.sh` writes the git-ignored `infra/monitoring/rendered/` (rules, scrape files, Alertmanager
   config) from `.env` (defaults in `.env.example`). `scripts/ci/bootstrap.sh` runs it in CI.
2. `scripts/ingress-render.sh` (spec 003) picks up `infra/monitoring/ingress.caddy`; `docker compose up -d --wait`.
3. UIs, verified against the lab root: `https://prometheus.lab.internal`, `https://alertmanager.lab.internal`,
   `https://mailpit.lab.internal` (through the ingress and lab DNS).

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

Access decision (FR-12): the UIs have no authentication. Anyone who can reach the ingress on the LAN can use them; this
is accepted for the LAN-only lab until a central authentication capability exists. Nothing is published beyond
`INGRESS_BIND_ADDR`.

## What is collected
- Host: CPU, memory, per-filesystem disk and NIC metrics (`node-exporter`).
- Containers: per-container state and resource use (`telegraf`, Docker input).
- Reachability and certificates: blackbox HTTPS probes of `ca.lab.internal`, `hello.lab.internal` and
  `sample.lab.internal`, with `probe_ssl_earliest_cert_expiry`; step-ca metrics where it serves them.
- The monitoring components themselves (Prometheus, Alertmanager, Mailpit and the exporters).

## Add a service
1. Create `infra/<service>/monitoring.yml` containing a normal Prometheus `scrape_configs:` list; see
   `infra/hello/monitoring.yml` for a certificate probe. Scrapes over HTTPS must set `tls_config.ca_file`
   (`/pki/root_ca.crt`); disabling certificate verification and a `tls_config` without `ca_file` are rejected.
2. Run `scripts/monitoring-reload.sh`. It re-renders `infra/monitoring/rendered/` and tells Prometheus to reload (SIGHUP),
   no restart. No central list or `prometheus.yml` is edited.
3. Check the job under Targets at `https://prometheus.lab.internal/targets`, or with
   `curl --cacert pki/certs/root_ca.crt https://prometheus.lab.internal/api/v1/targets`.

## Alert rules and thresholds
Rule templates live in `rules/*.rules.yml.tmpl` and are rendered with thresholds from `.env`; unit tests are in
`tests/`. Defaults are in `.env.example`:

| Variable | Default | Meaning |
|----------|---------|---------|
| `MON_DOWN_FOR` | `2m` | how long a target or probe must fail before it alerts |
| `MON_CERT_WARN_DAYS` / `MON_CERT_CRIT_DAYS` | `10` / `3` | `CertificateExpiringSoon` / `CertificateExpiryCritical` |
| `MON_DISK_USED_RATIO` | `0.85` | `DiskUsageHigh` |
| `MON_DISK_PREDICT_HOURS` | `24` | `DiskFillingUp` (predicted full within this time) |
| `MON_EVAL_INTERVAL` | `15s` | rule evaluation interval |

Alerts: `TargetDown`, `ProbeFailed`, `ContainerDown`, `CertificateExpiringSoon`, `CertificateExpiryCritical`,
`DiskUsageHigh`, `DiskFillingUp`, `MonitoringComponentDown`, `AlertDeliveryFailing` and the always-firing `Watchdog`.
To tune: change the value in `.env` (or edit a template for a new rule and add a case in `tests/`), then run
`scripts/monitoring-reload.sh`.

List currently firing alerts:
`curl --cacert pki/certs/root_ca.crt https://alertmanager.lab.internal/api/v2/alerts?active=true`
or open `https://alertmanager.lab.internal` or the Alerts page of Prometheus.

### Self-renewed certificates
Some servers renew their own certificate on a short lifetime. The CA issues its own server certificate (the
one `https://ca.lab.internal:9000` presents) with 24 hours and renews it itself, so its remaining lifetime is
always below `MON_CERT_WARN_DAYS` and `MON_CERT_CRIT_DAYS` and the expiry alerts would fire on a healthy lab
(spec 011). Such an endpoint is declared **in its own probe job**: add this to the job's `relabel_configs` in
`infra/<service>/monitoring.yml` (see `infra/step-ca/monitoring.yml`):

```yaml
      - target_label: self_renewed
        replacement: "true"
```

The expiry rules select `probe_ssl_earliest_cert_expiry{self_renewed!="true"}`, so a labelled endpoint is left
out of `CertificateExpiringSoon` and `CertificateExpiryCritical` but stays probed and keeps its
`probe_ssl_earliest_cert_expiry` metric. An unreachable CA, or a certificate that was not renewed and has
expired (it then fails verification), still fires `ProbeFailed`. No rule names a job or instance; the check
`scripts/monitoring-rules-check.sh` fails if one does.

### One-shot services
A service that is meant to run once and exit (a bootstrap or initialisation container) declares it in its
Compose definition with the label

```yaml
    labels:
      lab.oneshot: "true"
```

Telegraf exports it as the metric label `lab_oneshot` (`docker_label_include` in `telegraf.conf`). `ContainerDown`
leaves out a service that carried the label, so a one-shot that exited with code 0 raises no alert and no rule
has to change when one is added. A one-shot that exited with a **non-zero** code still fires `ContainerDown`
(a failed bootstrap is a real problem); once its container is removed the alert ends. Services without the label
(everything long-running) alert as before when no container of them runs for `MON_DOWN_FOR`, which includes a
crash loop. The lab itself has no one-shot service since spec 011 (see [step-ca](../step-ca/README.md#database-volume)).

After a change to `telegraf.conf` restart Telegraf (`docker compose restart telegraf`), because it reads its
configuration at start. Test: `scripts/monitoring-test-alerts.sh oneshot` starts two throw-away labelled one-shots
(`infra/monitoring/compose.test.yaml`, exit 0 and exit 1) and shows that only the failing one alerts.

`scripts/hygiene-smoke.sh quiet` checks that on a healthy, freshly started lab only `Watchdog` fires (after
`MON_DOWN_FOR` plus the other delays). On a lab that really has a problem, for example a full host disk, name the
alerts to skip with `QUIET_IGNORE="DiskUsageHigh"` for local runs; CI never sets it.

## Retention
`METRICS_RETENTION_DAYS` (default 15) sets `--storage.tsdb.retention.time`; a fixed ceiling
`--storage.tsdb.retention.size=10GB` (edit `compose.yaml` to change it) applies as well, so the TSDB uses at most
about 10 GB. To change retention: set `METRICS_RETENTION_DAYS` in `.env`, run `docker compose up -d prometheus`, and
confirm with `curl --cacert pki/certs/root_ca.crt https://prometheus.lab.internal/api/v1/status/flags`
(`storage.tsdb.retention.time`). Data lives in the `prometheus-data` volume and survives restarts.

## Alert channel
Alertmanager sends mail (`ALERT_EMAIL_FROM` to `ALERT_EMAIL_TO` in `.env`) over SMTP STARTTLS to Mailpit, which keeps
the newest 500 messages and shows them at `https://mailpit.lab.internal`. To use a real mail server, change the
receiver in `alertmanager.yml.tmpl` (smarthost, TLS verified against the lab root or a public CA, credentials as
Docker secrets, never in git) and re-run `scripts/monitoring-reload.sh`. `Watchdog` always fires; a missing
Watchdog at a dead-man's-switch service would indicate that alerting itself is broken.

### Mailpit certificate renewal
Mailpit reads its SMTP certificate from the `mon-tls-data` volume and cannot reload it. After a renewal (Caddy renews
about every 20 days for 30-day leaves) run `scripts/monitoring-reload.sh`: it restarts `mailpit` when the certificate is newer
than the container. Until then the old certificate is served until it expires.

## Tests
After `scripts/ci/bootstrap.sh` and `docker compose up -d --wait`:
- `scripts/monitoring-smoke.sh`: health, queries over verified HTTPS, retention flags, restart persistence, TLS checks.
- `scripts/monitoring-test-alerts.sh cert|down|discover|self|all`: end-to-end alerts and mail delivery.
- `scripts/monitoring-compose-check.sh`, `scripts/monitoring-check-tls.sh`, `scripts/monitoring-docs-check.sh`: static checks.
- Rule unit tests: `promtool test rules infra/monitoring/tests/*.test.yml` (run with the pinned Prometheus image).

All of these also run in the CI `smoke` job via `scripts/ci/smoke.sh`.

## Troubleshooting
- `mailpit` exits at start with `TLS certificate not found`: `mon-tls` has not issued the certificate yet; the
  `depends_on` healthcheck normally prevents this. Check `docker compose logs mon-tls`.
- Prometheus has no rules, or Alertmanager exits for a missing config: run `scripts/monitoring-render.sh` before
  `docker compose up` (the rendered directory is bind-mounted; bootstrap does this in CI).
- A target is down with a certificate error: the name must resolve in lab DNS and the scrape must use
  `tls_config.ca_file`; check `https://prometheus.lab.internal/targets` for the error.
- No container metrics: set `DOCKER_SOCK_GID` in `.env` to the socket's group id and recreate `telegraf`.
- No alert mail: look at `AlertDeliveryFailing`, `docker compose logs alertmanager` and the Mailpit certificate renewal note above.
