# Plan 006: Dashboards and visualization for metrics and logs
Spec: ./spec.md   ·   Research: ./research.md (Grafana OSS accepted, binding; Perses is the documented fallback)   ·   Issue: #42   ·   ADR: [0006](../../docs/adr/0006-dashboards-grafana.md)

## Architecture overview
One **Grafana OSS** container (`grafana`) is the single UI. It reads metrics from Prometheus (spec 004) and logs from VictoriaLogs (spec 005) over the internal `lab-backend` network, and gets every data source, dashboard folder and dashboard from files in git (`infra/dashboards/`). Humans and smoke checks reach it only through the spec 003 ingress at `https://grafana.lab.internal` (certificate from step-ca via ACME, name from CoreDNS). Login is one shared administrator credential from a Docker secret; anonymous access is off.

```mermaid
flowchart LR
  subgraph Git["git (versioned)"]
    PV[infra/dashboards/provisioning/<br/>datasources, dashboard providers]
    DJ[infra/dashboards/dashboards/*.json<br/>host, containers, certificates, logs]
    IR[infra/dashboards/ingress.caddy<br/>monitoring.yml, compose.yaml, Dockerfile]
  end
  subgraph Backend["lab-backend (internal, spec 003)"]
    G[grafana<br/>custom image: Grafana OSS + VictoriaLogs plugin<br/>sqlite on grafana-data volume]
    P[prometheus :9090<br/>spec 004]
    VL[victorialogs :9428<br/>Basic Auth, spec 005]
    ING[ingress Caddy :443]
  end
  PV & DJ -->|read-only mounts| G
  G -->|PromQL, plain HTTP internal hop| P
  G -->|LogsQL, Basic Auth from Docker secret| VL
  ING -->|reverse_proxy grafana:3000| G
  OP[LAN operator / smoke client] -->|DNS grafana.lab.internal, HTTPS + login| ING
  ING -->|ACME http-01| CA[step-ca]
  P -.->|scrape grafana:3000/metrics| G
```

Reuses, does not duplicate: the spec 003 ingress (TLS, route file `infra/dashboards/ingress.caddy`, `lab_tls`, `lab-backend`), the spec 002 records file, the lab root `pki/certs/root_ca.crt` for `curl --cacert`, the spec 004 certificate probes (`probe_ssl_earliest_cert_expiry`) and thresholds, the per-service `monitoring.yml` pattern, the render/docs-check/compose-check script pattern and the `scripts/ci/*` hooks. No new CA, ACME client, proxy, store or collector.

**Dependencies:** specs 001 to 005 implemented first (spec decision): `lab-backend`, `lab_tls`, Prometheus with Telegraf/node-exporter/blackbox data, VictoriaLogs plus collector. Planning does not need them; implementation does.

### Data sources (FR-2, FR-11)
| Name (uid) | Type | URL | Auth / TLS |
|------------|------|-----|------------|
| `lab-metrics` | built-in `prometheus` | `http://prometheus:9090` (`access: proxy`) | none: Prometheus has no auth (spec 004, FR-12). Plain HTTP on internal `lab-backend`, the same documented hop the ingress uses. |
| `lab-logs` | plugin `victoriametrics-logs-datasource` | `http://victorialogs:9428` (`access: proxy`) | Basic Auth, user `${LOGS_USER}`, password read from the existing Docker secret `logs_password` through `$__file{/run/secrets/logs_password}` in the provisioning file (spike confirms). Plain HTTP internal hop, as spec 005 defines. |

Both have `editable: false`, fixed uids and `prune: true`. **No spec 004 or 005 compose or config file changes** (FR-11): Grafana simply joins `lab-backend`, where Prometheus and VictoriaLogs already are. The cost: Grafana can reach every `lab-backend` member; accepted (all are internal, authenticated or read-only UIs) and listed in the README. The research's "TLS to stores" point is moot by design: the stores' defined transport is plaintext on internal networks, so no CA setting is needed on the data sources; Grafana's own TLS (to humans) is the ingress.

### Dashboards (FR-5 to FR-8), folder `Lab`
Provider `lab` reads `/etc/grafana/dashboards/*.json` into folder `Lab` with `allowUiUpdates: false`, `disableDeletion: true`, `updateIntervalSeconds: 30`. Fixed dashboard uids make the smoke checks stable.

| uid | Content |
|-----|---------|
| `lab-host` | CPU %, memory used/available, filesystem used per mount, network in/out (node-exporter `node_*`). |
| `lab-containers` | Variable `service` (Compose service, from `label_values` of the Telegraf series). Per service: CPU %, memory, running state, restart count (`docker_container_*`; label names confirmed in T1). Panel **data links** open `lab-logs` with `var-service` and the current time range (`${__url_time_range}`), which is the metrics-to-logs jump of FR-8. |
| `lab-certificates` | Table of every `probe_ssl_earliest_cert_expiry` series (ingress names, `*.mon` machine endpoints, CA endpoint) with expiry time and remaining days, plus root and intermediate (see below). **Highlighting uses the spec 004 alert series** (`ALERTS{alertname=~"CertificateExpiringSoon\|CertificateExpiryCritical"}`) so the warning and critical thresholds stay single-sourced in `.env` (`MON_CERT_WARN_DAYS`, `MON_CERT_CRIT_DAYS`) and are not copied into dashboard JSON. Cost: highlighting lags by the alert's `for: 1m`. |
| `lab-logs` | Logs panel on `lab-logs`, variables `service` (all/one) and free-text filter; time range from the dashboard picker; a link back to `lab-containers` with the same range. Ad-hoc search works in Explore (read-only data source, queries allowed). |

### Root and intermediate expiry (FR-7, AC-7)
Blackbox only reports the served leaf and, depending on version, a chain metric. Spec 004 does not expose root or intermediate expiry, so the plan adds it with the smallest change, decided in T1 by measurement, in this order:
1. **Preferred:** blackbox `probe_ssl_last_chain_expiry_timestamp_seconds` (if v0.30.0 emits it) against `ca.lab.internal:9000` covers the intermediate chain tail with **no new service**; the root, which servers do not send, still needs a source.
2. **Fallback (planned unless T1 shows 1 covers both):** a tiny `cert-metrics` service in `infra/dashboards/` with its own `monitoring.yml`: loop with the already pinned `smallstep/step-cli` that runs `step certificate inspect` on `pki/certs/root_ca.crt` and `pki/certs/intermediate_ca.crt` (read-only mounts of public certs) every 5 minutes, writes `lab_pki_certificate_not_after_seconds{name="root|intermediate"}` to a file and serves it on `lab-backend`-adjacent `lab-mon`; Prometheus scrapes it. Public certificates only, no keys (the existing `pki-check-root-key-absent.sh` guard stays). The image pin, serving mechanism and healthcheck are fixed in T1; if it needs more than one small service the plan returns as an amendment.
Remaining lifetime is `value - time()` in the dashboard. A matching alert rule is **out of scope** (spec 004's rules stay unchanged).

## Services & images (pinned versions)
| Service | Image | Notes |
|---------|-------|-------|
| `grafana` | local build `infra/dashboards/Dockerfile` `FROM grafana/grafana:13.3.3@sha256:0446304a3080a17bd1a795e37471547791d04ca3a72f40279013202e04a61e64` | Multi-arch index digest from the Docker Hub tags API (accessed 2026-12-10; amd64 `sha256:2bffd29b…`, 512 MB uncompressed). Latest is 13.4.0 (2026-12-08, index `sha256:0dcf4655bb133fe9f477dadc16c89b28d3da234b4598221ea693c391ac0d68b2`); the older 13.3 patch line is chosen because 13.4.0 was two days old when planned, both got the same day's security fixes, and the image-update PRs (issue #46) will move it. Stock (non-distroless) image, AGPL-3.0 unmodified. |
| plugin `victoriametrics-logs-datasource` | **0.34.0** (grafana.com plugin API, 2026-11-10, requires Grafana >= 10.4.0, signed) | Baked into the image at build time (`grafana cli plugins install victoriametrics-logs-datasource 0.34.0`, or a checksum-verified zip, whichever T1 proves reproducible) so start-up needs no internet (NFR-6, NFR-7). Never `GF_INSTALL_PLUGINS`. The build needs the network once; the built image is cached/loaded in CI. |
| `cert-metrics` (only if T1 requires it) | `smallstep/step-cli` at the pin already in `docs/stack.md` (0.31.0, digest from spec 001) | See above. |

Defaults: `restart: unless-stopped`, json-file log driver (10m x 3), `no-new-privileges`, `cap_drop: [ALL]`, `read_only: true` with tmpfs `/tmp`, `pids_limit`, `mem_limit: 512m` initial (tuned from measurement in T4, NFR-5; target idle well under 200 MB RSS, to be confirmed), never `privileged`, no Docker socket, no host paths.

## Networks, ports, DNS names
| Network | Kind | Members | Purpose |
|---------|------|---------|---------|
| `lab-backend` (spec 003, internal) | | `grafana` | Reaches `prometheus`, `victorialogs`; the ingress reaches `grafana:3000` |
| `lab-mon` (spec 004, internal) | | `cert-metrics` only, if needed | Prometheus scrapes it |

- **No host ports published.** The LAN entry is the ingress on 443.
- DNS: `grafana.lab.internal` is added to `infra/coredns/records.txt`. Route file `infra/dashboards/ingress.caddy`: `grafana.lab.internal { import lab_tls; @metrics path /metrics*; respond @metrics 404; reverse_proxy grafana:3000 }`. Blocking `/metrics` at the ingress keeps the unauthenticated Prometheus endpoint internal (Prometheus scrapes `grafana:3000` directly on `lab-backend`); the ingress Caddyfile does not change (spec 003 AC-7).

## Volumes & persistence
- `grafana-data` (`/var/lib/grafana`): sqlite database, sessions, plugin state. **Not the source of truth**: it can be deleted and recreated (AC-9). Hand-made dashboards, saved queries and preferences live only here and are lost with it; documented in the README (FR-4).
- Read-only bind mounts: `infra/dashboards/provisioning` -> `/etc/grafana/provisioning`, `infra/dashboards/dashboards` -> `/etc/grafana/dashboards`, secrets via Docker secrets.
- `GF_PATHS_PLUGINS` stays inside the image (baked plugin), so the root filesystem is read-only apart from `grafana-data` and tmpfs.

## Secrets & config
- **Credential (FR-10):** Docker secret `grafana_admin_password` from git-ignored `infra/dashboards/secrets/grafana_admin_password`, read through `GF_SECURITY_ADMIN_PASSWORD__FILE=/run/secrets/grafana_admin_password`; user `GF_SECURITY_ADMIN_USER=${GRAFANA_ADMIN_USER:-admin}`. `scripts/dashboards-bootstrap.sh` generates a random password if the file is absent (documented bootstrap, called by `scripts/ci/bootstrap.sh`). Committed: `infra/dashboards/secrets/grafana_admin_password.example`, `.env.example` entries `GRAFANA_ADMIN_USER`.
- The VictoriaLogs password is the **existing** `logs_password` secret (spec 005), mounted read-only into `grafana`; no second copy. `LOGS_USER` comes from `.env`.
- Hardening via `GF_*` env: `GF_AUTH_ANONYMOUS_ENABLED=false`, `GF_USERS_ALLOW_SIGN_UP=false`, `GF_SECURITY_DISABLE_GRAVATAR=true`, `GF_ANALYTICS_REPORTING_ENABLED=false`, `GF_ANALYTICS_CHECK_FOR_UPDATES=false`, `GF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES=false`, `GF_PLUGINS_PLUGIN_ADMIN_ENABLED=false` (no runtime plugin installs, NFR-7), `GF_SERVER_ROOT_URL=https://grafana.lab.internal`, `GF_METRICS_ENABLED=true`, `GF_SECURITY_COOKIE_SECURE=true`, `GF_SECURITY_COOKIE_SAMESITE=lax`, `GF_SECURITY_SECRET_KEY__FILE` from a generated secret `grafana_secret_key` (bootstrap-generated, git-ignored). T1 confirms each setting name against 13.3.3.
- **SSO later (specs 007/008):** switch on `[auth.generic_oauth]` (documented as available in OSS) or `[auth.proxy]` behind the ingress `forward_auth`, and set `oauthPassThru`-style identity forwarding on `lab-logs` if wanted. Dashboards and data sources are unchanged, so no redesign (FR-10).

## Security considerations
- Only the ingress on 443 is LAN-facing, TLS from the lab CA, login required, anonymous and sign-up off, no `-k` anywhere (grep check). Unauthenticated `/api/*` requests get 401.
- A shared admin credential is accepted by the owner. Grafana admin could add a data source pointing anywhere on `lab-backend`/internal networks; mitigated by read-only provisioning (data sources `editable: false`), but the admin role can still create ad-hoc Explore queries against provisioned sources only. Accepted.
- Grafana holds the logs password inside its container (via the mounted secret, not in git or env). It is read by the provisioner at start; rotate by recreating the container.
- Read-only provisioned content: `editable: false`, `allowUiUpdates: false`, `disableDeletion: true`. These flags are documented but their effect (UI and API rejection, AC-8) is verified in T1 against 13.3.3, as the research demanded.
- **No NFR-2 exceptions:** no socket, no host mounts, no privileged mode. `lab-backend` membership is the only broader access and is listed above.
- Plugin supply chain: pinned version, signed plugin, baked at build time, no runtime installs. AGPL-3.0 applies; the lab runs it unmodified (research open question 1, owner accepted by merging the research PR).
- Known risk: frequent Grafana advisories; the LAN-only, authenticated design and the image-update PRs are the mitigation.

## Observability (metrics, logs, healthchecks)
- Healthcheck: `wget -q -O /dev/null http://127.0.0.1:3000/api/health` (busybox `wget` in the stock image, confirmed in T1; fallback is a `grafana` CLI/`curl` check), interval 15s, `start_period` 30s. `docker compose ps` shows state (NFR-4).
- Metrics: `infra/dashboards/monitoring.yml` adds the scrape job `grafana` (`grafana:3000/metrics`, plain HTTP on `lab-backend`, listed plaintext hop). No new alert rules (out of scope); the existing `up == 0` rule covers it.
- Logs: json-file driver; the spec 005 collector picks them up with no configuration.

## Test / validation strategy (maps to ACs)
Checks live in `scripts/dashboards-smoke.sh` (called from `scripts/ci/smoke.sh`), `scripts/dashboards-validate.sh` (static, no stack), `scripts/dashboards-compose-check.sh`, `scripts/dashboards-docs-check.sh` and `scripts/dashboards-check-tls.sh`. The smoke client is a throw-away container on the lab networks using the pinned curl image from `scripts/ingress-smoke.sh`, with `curl --cacert pki/certs/root_ca.crt -u admin:<secret>` against `https://grafana.lab.internal`; queries go through Grafana's datasource proxy API `/api/datasources/proxy/uid/<uid>/...` and `/api/ds/query`.

| AC | Validation |
|----|------------|
| AC-1 | `docker compose up -d --wait`; `docker inspect -f '{{.State.Health.Status}}'` is `healthy` for `grafana` (and `cert-metrics` if present). |
| AC-2 | `curl --cacert root_ca.crt https://grafana.lab.internal/api/health` succeeds; the same without `--cacert` fails verification; `openssl s_client ... -verify_return_error` exits 0 and the issuer is the lab intermediate (ACME-issued; `ingress` logs show the order). `dashboards-check-tls.sh` greps `infra/dashboards`, `scripts/dashboards-*` for `-k`, `--insecure`, `insecure_skip_verify`, `skip_verify`, `tlsSkipVerify`, `no-check-certificate`; CI runs it. |
| AC-3 | `GET /api/dashboards/uid/lab-host` and `/api/search` without credentials return 401; with the secret-supplied admin credential return 200. Anonymous login page request does not expose data. |
| AC-4 | After `docker compose down -v` + up: `/api/search?type=dash-db` lists exactly the uids `lab-host`, `lab-containers`, `lab-certificates`, `lab-logs` in folder `Lab`; `/api/datasources` lists `lab-metrics`, `lab-logs`. |
| AC-5 | Via `/api/ds/query` on `lab-metrics`: `node_memory_MemAvailable_bytes` and `docker_container_cpu_usage_percent{com_docker_compose_service="prometheus"}` (label confirmed in T1) each return >= 1 sample. Better: the smoke script extracts and runs the actual `expr` of one host and one container panel from the provisioned JSON, so the dashboard queries are what is tested. |
| AC-6 | A throw-away marker container (the spec 005 `logmark` pattern) prints `MARK-<uuid>`; polling `/api/ds/query` on `lab-logs` with `service:=logmark` returns it within 60 s, and the same query for `service:=hello` does not. |
| AC-7 | Queries of the `lab-certificates` panels return an expiry for `ca.lab.internal`, `hello.lab.internal`, one `*.mon.lab.internal` endpoint, root and intermediate; each `value - time()` is positive. |
| AC-8 | Authenticated `POST /api/dashboards/db` overwriting `lab-host`, `DELETE /api/dashboards/uid/lab-host`, `PUT /api/datasources/uid/lab-metrics` and `DELETE /api/datasources/uid/lab-logs` all return 4xx (400/403/409); an ad-hoc `/api/ds/query` still returns 200. |
| AC-9 | Export `.dashboard` of the four uids via the API (normalised with `jq -S 'del(.id,.version)'` because those two fields are instance counters, not content); `docker compose rm -sf grafana`, `docker volume rm` the data volume, `up -d --wait`; export again; `diff` is empty. The same files are also diffed against the git-tracked JSON after the provisioner's own defaults are applied, so a drift between repo and UI is caught. |
| AC-10 | `dashboards-validate.sh` (no stack; runs `jq`/`yq`, optionally the pinned Grafana image for `grafana cli` lint if T1 finds one): JSON and YAML well-formed; every `datasource.uid` in dashboards exists in the provisioned data sources; every `$var` used in a query is defined in `templating.list` or is a Grafana builtin; uids unique; the folder exists. |
| AC-11 | `dashboards-compose-check.sh` over `docker compose config --format json`: healthcheck, `restart`, `logging.driver`, image pinned by tag and digest (Dockerfile `FROM` checked too), no `latest`, not privileged, no `ports`, no socket. `gitleaks` in CI; `git ls-files` credentials only as `*.example`. |
| AC-12 | `dashboards-docs-check.sh`: README headings *What is provisioned*, *Add or change a dashboard*, *Read-only rule*, *Access and authentication*, *Certificate dashboard*, *Offline check*, *Troubleshooting* (the FR-12 list). |
| AC-13 | A client using only the lab DNS resolves `grafana.lab.internal` to `LAB_HOST_IPV4`; on an `internal: true` test network with no route out (pattern of specs 003/005) login, a metrics query and a logs query succeed. `docker exec grafana wget -T3 -q -O- http://example.com` fails. The manual check from a real LAN device is documented in the README. |
| AC-14 | CI check `scripts/dashboards-compose-check.sh` runs `git diff --name-only origin/main...` and fails if any file outside this plan's list changed: new `infra/dashboards/**`, `scripts/dashboards-*`, plus the edits below. The existing 004/005 smoke scripts run unchanged in the same CI job. |

**Edits outside `infra/dashboards/` (complete list, FR-11 / AC-14):** `compose.yaml` (one `include`), `infra/coredns/records.txt` (one record), `.env.example` (`GRAFANA_ADMIN_USER`), `.gitignore` (`infra/dashboards/secrets/*` except `*.example`), `scripts/ci/bootstrap.sh` and `scripts/ci/smoke.sh` (hooks), `docs/stack.md`, `docs/adr/`, README index lines. **No change** to any `infra/monitoring/` or `infra/logs/` file.

## Alternatives considered & decisions (-> ADR 0006)
- **Grafana OSS vs Perses vs OpenObserve vs no tool:** decided in research (3.90 / 3.05 / 2.10 / 3.00), binding. Perses stays the fallback if the T1 spike fails.
- **Custom image with baked plugin** instead of `GF_INSTALL_PLUGINS` (needs internet at every start): chosen for NFR-6/NFR-7.
- **Data sources over plain HTTP on `lab-backend`** instead of going back out through the ingress (needs DNS and the CA inside the container, and ties the data path to the ingress): chosen, matches the plaintext-hop pattern of 003/004/005, and needs no change to 004/005.
- **Thresholds from the 004 alert series** instead of copying them into JSON or rendering dashboards from `.env`: one source of truth, no render step, lag of one `for:` period.
- **Static dashboards-as-JSON** (hand-exported, reviewed in PRs) rather than Grafonnet/Jsonnet generators: one more toolchain for four dashboards.
- **Container UID/permissions:** the stock image runs as uid 472; the data volume is initialised by Docker from the image path, checked in T1 with `read_only: true`.

## Risks
- **Read-only enforcement (AC-8) and plugin offline/signing** are documented but unproven for 13.3.3; T1 proves both and records results in `research-notes.md`. Failure means the research fallback (Perses) via a plan amendment.
- **Plugin build reproducibility:** `grafana cli plugins install` fetches from grafana.com at build time; if it cannot be pinned by checksum, T1 switches to a checksum-verified zip.
- **Root/intermediate expiry source** is not in spec 004 (see above); worst case one extra small service.
- **Telegraf label names** for the container panels (research 004 left them unverified) are confirmed in T1 against the running stack.
- **AGPL-3.0** acceptable for unmodified self-hosting; flagged to the owner in research.
- **Image size** about 500 MB (acceptable for one container; first CI run pulls it).
- **Ordering:** implementation is blocked until specs 004 and 005 are implemented on `main`; a slip blocks implementation, not this plan.
- **Shared admin credential** gives full admin to anyone who knows it; replaced by SSO later.
