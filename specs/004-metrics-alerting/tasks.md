# Tasks 004: Metrics collection and alerting for the lab
Spec: ./spec.md · Plan: ./plan.md · Research: ./research.md · ADR: [0004](../../docs/adr/0004-metrics-prometheus-alertmanager.md) · Issue: #40
Legend: [ ] todo · [x] done · [P] parallelizable (no dependency on sibling [P] tasks)

Prerequisite: specs 001, 002 and 003 are implemented (CA, DNS, ingress, `hello` sample, `lab-backend`). T1 may start earlier, but T4 onward waits for spec 003's ingress. Every task keeps CI green: the first monitoring `compose.yaml` include (T4) ships with its `scripts/ci/bootstrap.sh` change; `scripts/ci/smoke.sh` is extended only when the script it calls exists. No task touches `.github/workflows/`.

- [x] T1 Validate plan assumptions and resolve digests (spike, no merged infra)
  - Files: `specs/004-metrics-alerting/research-notes.md` (findings and deviations only; digests are written into compose files in T4 and T5)
  - Covers: AC-1, AC-3, AC-10, AC-17 (de-risks)
  - Depends on: none (needs registry access and the running step-ca)
  - Done when: a throw-away run records, with commands and results: (1) every image name in the plan resolves, and `tag@sha256` digests for all seven images are noted; (2) node-exporter with `network_mode: host` can bind the `lab-mon` bridge gateway address on an `internal: true` network, or the fallback is documented; (3) cAdvisor runs unprivileged, with and without the Docker socket, and the exact expression for a stopped container (`container_last_seen` staleness) is fixed; (4) step-ca 0.30.2 serves metrics when `MetricsAddress` is set; (5) Mailpit accepts SMTP STARTTLS with the `mailpit.mon.lab.internal` certificate files and picks up renewals, plus the message-cap option, the readiness endpoint and the `/api/v1/search` paths; (6) Caddy obtains per-name ACME http-01 certificates for `*.mon.lab.internal` from `lab-pki` aliases. Every deviation is listed and, if the spec or plan is affected, sent back as a separate spec/plan PR (never silently).

- [ ] T2 Scaffolding: ignores, env example, DNS names
  - Files: `.gitignore` (add `infra/monitoring/rendered/`), `.env.example` (add `METRICS_RETENTION_DAYS=15`, `MON_DOWN_FOR=2m`, `MON_CERT_WARN_DAYS=10`, `MON_CERT_CRIT_DAYS=3`, `MON_DISK_USED_RATIO=0.85`, `MON_DISK_PREDICT_HOURS=24`, `MON_EVAL_INTERVAL=15s`, `MON_NET_SUBNET=172.31.54.0/24`, `ALERT_EMAIL_FROM`, `ALERT_EMAIL_TO` with `lab.internal` placeholders), `infra/coredns/records.txt` (add `prometheus.lab.internal`, `alertmanager.lab.internal`, `mailpit.lab.internal`)
  - Covers: AC-7 (single knob defined), AC-12 (names), AC-16, NFR-2, NFR-8
  - Depends on: T1
  - Done when: `git check-ignore infra/monitoring/rendered/x .env` matches; `git ls-files` lists `.env.example` and no `.env` or rendered files; `scripts/dns-smoke.sh` still passes with the new records; `yamllint .` clean.

- [ ] T3 Render and reload scripts, rule templates and rule unit tests
  - Files: `scripts/monitoring-render.sh`, `scripts/monitoring-reload.sh`, `infra/monitoring/prometheus.yml`, `infra/monitoring/alertmanager.yml.tmpl`, `infra/monitoring/rules/*.rules.yml.tmpl` (service-down, cert-expiry, disk-filling, monitoring-self incl. `Watchdog`), `infra/monitoring/tests/*.test.yml` (promtool unit tests: disk threshold and prediction, service down, cert expiry, self-monitoring)
  - Covers: AC-6, AC-9 (mechanism), AC-11 (render rejects `insecure_skip_verify` and `tls_config` without `ca_file`), AC-15, FR-6, FR-9, NFR-7, NFR-8
  - Depends on: T1
  - Done when: with two example `infra/*/monitoring.yml` files, `scripts/monitoring-render.sh` writes `infra/monitoring/rendered/{scrape.d/*.yml,rules/*.rules.yml,alertmanager.yml}` atomically and idempotently, with thresholds from `.env` (defaults from `.env.example`); it exits non-zero on a scrape file with `insecure_skip_verify` or a `tls_config` lacking `ca_file`; `docker run --rm` of the pinned Prometheus image passes `promtool check rules` on the rendered rules and `promtool test rules infra/monitoring/tests/*.test.yml` (the disk-filling alert fires on the synthetic series, no disk is filled); `amtool check-config` passes on the rendered Alertmanager config; `shellcheck` and `yamllint .` clean. No `compose.yaml` yet, so CI is unaffected.

- [ ] T4 Core stack with CI hook: Prometheus, Alertmanager, Mailpit and `mon-tls`
  - Files: `infra/monitoring/{compose.yaml,Caddyfile,ingress.caddy}`, `compose.yaml` (add `include:` for `infra/monitoring/compose.yaml`), `scripts/ci/bootstrap.sh` (append: write monitoring defaults into the CI `.env` and run `scripts/monitoring-render.sh` before `compose up`; existing PKI, DNS and ingress lines keep working), `docs/stack.md` (digests for the four images)
  - Covers: AC-1, AC-10, AC-12, AC-14 (volumes), AC-17 (partly), FR-1, FR-7, FR-8, FR-10, FR-12, NFR-3, NFR-4, NFR-5, NFR-9
  - Depends on: T2, T3 and the spec 003 ingress
  - Done when: after `scripts/ci/bootstrap.sh`, `docker compose up -d --wait` reports `prometheus`, `alertmanager`, `mailpit` and `mon-tls` healthy; `docker compose config` shows images as `tag@sha256`, `restart: unless-stopped`, json-file logging with limits, healthchecks, `read_only`, `cap_drop: [ALL]`, `no-new-privileges`, `pids_limit`, `mem_limit`, no `ports`, no `privileged`, the volumes `prometheus-data`, `alertmanager-data`, `mailpit-data`, `mon-tls-data`, the flags `--storage.tsdb.retention.time=${METRICS_RETENTION_DAYS:-15}d` and `--storage.tsdb.retention.size=10GB`, and neither `--web.enable-lifecycle` nor `--web.enable-admin-api`; `docker network inspect` shows `Internal=true` for `lab-mon`, `lab-pki` and `lab-backend`; `curl --cacert pki/certs/root_ca.crt https://prometheus.lab.internal/-/healthy` through the ingress and lab DNS returns 200 (likewise `alertmanager.` and `mailpit.`); `scripts/pki-smoke.sh`, `scripts/dns-smoke.sh` and the ingress smoke still pass; `yamllint` clean. (Adds the first monitoring `compose.yaml`, so the bootstrap change ships with it.)

- [ ] T5 Exporters and Prometheus wiring: node-exporter, cAdvisor, blackbox, CA and sample coverage
  - Files: `infra/monitoring/compose.yaml` (add the three exporters), `infra/monitoring/{Caddyfile,blackbox.yml,prometheus.yml}`, `infra/step-ca/monitoring.yml`, `infra/pki-sample/monitoring.yml`, `infra/hello/monitoring.yml` (hello is from spec 003), `infra/step-ca/ca.json.tmpl` (only if T1 shows step-ca metrics work; otherwise the blackbox probe of `https://ca.lab.internal:9000/health` covers the CA), `docs/stack.md` (digests)
  - Covers: AC-1, AC-2, AC-3, AC-11 (scrapes verify with `ca_file`), AC-17, FR-2, FR-3, FR-4, FR-9, NFR-3, NFR-6
  - Depends on: T4
  - Done when: `docker compose up -d --wait` reports all seven services healthy; a throw-away pinned client (lab root mounted read-only, `--dns $DNS_BIND_ADDR`, no `-k`) queries `https://prometheus.lab.internal/api/v1/query` and each of these returns at least one sample: `node_memory_MemAvailable_bytes`, `container_last_seen{container_label_com_docker_compose_service="prometheus"}`, `probe_success{job="ca"}` (or the step-ca metric from T1), and `probe_ssl_earliest_cert_expiry` for `ca.lab.internal`, `hello.lab.internal` and `sample.lab.internal`; every `*.mon.lab.internal` target is `up == 1`; only the documented exceptions (node-exporter host network and read-only `/`; cAdvisor read-only socket only if T1 requires it, proxied for `/metrics` only) appear in `docker compose config`; `yamllint` clean.

- [ ] T6 [P] Static checks: compose and TLS validators
  - Files: `scripts/monitoring-compose-check.sh`, `scripts/monitoring-check-tls.sh`
  - Covers: AC-11, AC-16, AC-17
  - Depends on: T5
  - Done when: `scripts/monitoring-compose-check.sh` passes on `docker compose config --format json` (healthcheck, restart, `logging.driver`, image `tag@sha256`, not `latest`, no `privileged`, no Docker socket except the documented read-only `cadvisor` exception, no `ports` on monitoring services) and fails on a deliberately broken copy (image without digest; added `ports`); `scripts/monitoring-check-tls.sh` finds none of `-k`, `--insecure`, `insecure_skip_verify`, `skip_verify`, `no-check-certificate` in `infra/monitoring`, `infra/*/monitoring.yml` and `scripts/monitoring-*` (its own pattern list excluded) and fails on a planted `insecure_skip_verify: true`; `git ls-files` shows only `*.example` for secret inputs; `shellcheck` clean.

- [ ] T7 [P] Smoke script and CI wiring
  - Files: `scripts/monitoring-smoke.sh` (pins the curl client image chosen in plan 003 T6), `scripts/ci/smoke.sh` (call `monitoring-smoke.sh`, `monitoring-compose-check.sh` and `monitoring-check-tls.sh` when present, with `dump` on failure)
  - Covers: AC-1, AC-2, AC-3, AC-7, AC-8, AC-10, AC-11, AC-12, AC-14, AC-15, AC-17
  - Depends on: T5 (and T6 for the two checks it calls; the hook calls them only when present)
  - Done when: `scripts/monitoring-smoke.sh` passes locally and in the CI `smoke` job, asserting: all seven services `healthy`; the AC-2 and AC-3 queries above over HTTPS with `--cacert`, no `-k`; `/api/v1/status/flags` shows `storage.tsdb.retention.time` equal to `${METRICS_RETENTION_DAYS}d` (and `7d` after a re-run with `METRICS_RETENTION_DAYS=7`) and `storage.tsdb.retention.size` equal to `10GB`; `openssl s_client -verify_return_error -CAfile` exits 0 for `prometheus.`, `alertmanager.` and `mailpit.lab.internal` at `INGRESS_BIND_ADDR`; `docker exec prometheus wget -T3 -q -O- http://example.com` fails; a sample recorded before `docker compose down && up -d --wait` is range-queryable afterwards; a wrong `--cacert` makes the check fail; `shellcheck` clean.

- [ ] T8 End-to-end alert tests
  - Files: `scripts/monitoring-test-alerts.sh` (modes `cert`, `down`, `discover`, `self`), `scripts/ci/smoke.sh` (call the modes when present, with shortened timings)
  - Covers: AC-4, AC-5, AC-9, AC-10, AC-13, FR-7, FR-8
  - Depends on: T7
  - Done when: `monitoring-test-alerts.sh cert` re-renders with `MON_CERT_WARN_DAYS=40`, reloads, sees `CertificateExpiringSoon` firing in Prometheus and a mail naming it in Mailpit (`/api/v1/search`), then restores thresholds; `down` with `MON_DOWN_FOR=30s` stops `hello`, sees the alert firing within 30 s plus one evaluation interval, the mail, and after `docker compose start hello` the resolved mail; `discover` creates a temporary `infra/zz-monitoring-test/monitoring.yml`, runs `scripts/monitoring-reload.sh`, finds the job in `/api/v1/targets`, shows `git diff` touches no central list or `infra/monitoring/prometheus.yml`, then removes the file; `self` stops `node-exporter` (`MonitoringComponentDown` fires) and separately `mailpit` (`AlertDeliveryFailing` fires) and restores both; everything runs with the monitoring containers on internal networks only and leaves the stack healthy; passes in the CI `smoke` job; `shellcheck` clean.

- [ ] T9 README, docs check and final docs
  - Files: `infra/monitoring/README.md` (headings *What is collected*, *Add a service*, *Alert rules and thresholds*, *Retention*, *Alert channel*, *Tests*, *Troubleshooting*; also the plaintext internal hops, the unauthenticated-LAN decision (FR-12), the maximum disk use of about 10 GB, how to list firing alerts), `scripts/monitoring-docs-check.sh`, `scripts/ci/smoke.sh` (call the docs check when present), `docs/stack.md` (final consistency)
  - Covers: AC-8, AC-18, FR-8, FR-12, FR-14
  - Depends on: T8
  - Done when: `scripts/monitoring-docs-check.sh` passes (all seven headings exist; README names `METRICS_RETENTION_DAYS` and the size ceiling) and fails on a copy with a heading removed; a walkthrough of the README bootstrap, *Add a service* and *Retention* steps on a fresh clone is recorded in the PR Verification section; `docs/stack.md` matches the compose images and tags; `shellcheck` and `yamllint .` clean.
