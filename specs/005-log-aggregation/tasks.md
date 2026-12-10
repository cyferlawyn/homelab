# Tasks 005: Centralized log aggregation
Spec: ./spec.md · Plan: ./plan.md · Research: ./research.md · ADR: [0005](../../docs/adr/0005-logs-victorialogs.md) · Issue: #41
Legend: [ ] todo · [x] done · [P] parallelizable (no dependency on sibling [P] tasks)

Prerequisite: specs 002 (DNS) and 003 (ingress, `lab_tls`, `lab-backend`, `hello` sample) are implemented; this is a spec decision. T1 may start earlier (it only needs registry access), T3 onward waits for the ingress. Every task keeps CI green: the first logs `compose.yaml` include (T3) ships with its `scripts/ci/bootstrap.sh` change; `scripts/ci/smoke.sh` and `scripts/ci/nightly.sh` are extended only when the script they call exists, each call guarded with `[ -x … ]` like the existing hooks. No task touches `.github/workflows/`.

- [ ] T1 Collector spike and plan assumptions (throw-away, no merged infra)
  - Files: `specs/005-log-aggregation/research-notes.md` (findings and deviations only; digests are written into compose files in T3 and T4)
  - Covers: AC-1, AC-5, AC-6, AC-8, AC-9 (de-risks)
  - Depends on: none (needs registry access and a Docker host)
  - Done when: a throw-away stack records, with commands and results: (1) candidate A (Alloy `discovery.docker` + `loki.source.docker` + `loki.source.journal` → VictoriaLogs) passes every criterion in the plan's spike table: Compose `service` label usable, a force-recreated container (new ID) is tailed from its first line, a collector restart resumes without loss, the journal source works in the stock image with read-only mounts, `/-/ready` usable as healthcheck; if A fails, candidate B (Vector) is run against the same criteria, and if both fail the result goes back as a plan-amendment PR (fallback C), not silently; (2) `-retention.maxDiskSpaceUsageBytes=1GiB` is accepted (or the lowest accepted value is noted); (3) the VictoriaLogs healthcheck form that works with `-httpAuth.*` on, and `-httpAuth.password=file://…` reading a Docker secret; (4) the smallest accepted `-retentionPeriod` and how older entries are treated (ingest drop vs background deletion), for AC-6; (5) image tags and `tag@sha256` digests of the chosen images are re-checked (newer exact Vector tag if B is used); (6) whether the CI runner exposes a readable journal to a container (AC-5). Every deviation is listed and, if spec or plan is affected, sent back as a separate spec/plan PR.

- [ ] T2 Scaffolding: ignores, env and secret examples, DNS name, bootstrap script
  - Files: `.gitignore` (ignore `infra/logs/secrets/*` except `*.example`), `.env.example` (add `LOGS_USER=lab`, `LOGS_RETENTION=7d`, `LOGS_MAX_DISK=1GiB`, `LOGS_NET_SUBNET=172.31.55.0/24`, `DOCKER_GID`), `infra/logs/secrets/logs_password.example`, `infra/coredns/records.txt` (add `logs.lab.internal`), `scripts/logs-bootstrap.sh` (creates a random password in `infra/logs/secrets/logs_password` if absent, mode 0600; sets `DOCKER_GID` in `.env` from the socket's group if unset; idempotent)
  - Covers: AC-12 (credentials only as `*.example`), AC-15 (name), FR-7 (single knob defined), FR-10, NFR-1, NFR-6
  - Depends on: T1
  - Done when: `git check-ignore infra/logs/secrets/logs_password` matches and `git ls-files infra/logs` lists only `*.example` for credentials; running `scripts/logs-bootstrap.sh` twice creates the secret once and leaves it unchanged the second time; `scripts/dns-smoke.sh` still passes with the new record; `shellcheck` and `yamllint .` clean. No `compose.yaml` yet, so CI is unaffected.

- [ ] T3 Store with CI hook: `victorialogs`, `lab-logs` network and ingress route
  - Files: `infra/logs/{compose.yaml,ingress.caddy}`, `compose.yaml` (add `include:` for `infra/logs/compose.yaml`), `scripts/ci/bootstrap.sh` (append: write logs defaults into the CI `.env` and call `scripts/logs-bootstrap.sh` before `compose up`; existing PKI, DNS, ingress and monitoring lines keep working), `docs/stack.md` (digest)
  - Covers: AC-1 (store), AC-7 (flags present), AC-10, AC-11, AC-12, FR-1, FR-7, FR-9, FR-10, NFR-2, NFR-3
  - Depends on: T2 and the spec 003 ingress
  - Done when: after `scripts/ci/bootstrap.sh`, `docker compose up -d --wait` reports `victorialogs` healthy; `docker compose config` shows the image as `tag@sha256` (open-source tag, not `-enterprise`, not `latest`), `restart: unless-stopped`, json-file logging with limits, healthcheck, `read_only`, `cap_drop: [ALL]`, `no-new-privileges`, `pids_limit`, `mem_limit`, no `ports`, no `privileged`, the volume `victorialogs-data`, `-retentionPeriod=${LOGS_RETENTION:-7d}`, `-retention.maxDiskSpaceUsageBytes=${LOGS_MAX_DISK:-1GiB}` and the password flag pointing at the Docker secret; `docker network inspect` shows `Internal=true` for `lab-logs`; a throw-away pinned client with the lab root (`--dns $DNS_BIND_ADDR`, no `-k`) gets 200 from `https://logs.lab.internal/select/vmui/` with `-u`, 401 without credentials, and a verification failure without `--cacert`; `scripts/pki-smoke.sh`, `scripts/dns-smoke.sh` and the ingress smoke still pass; `yamllint` clean. (First logs `compose.yaml`, so the bootstrap change ships with it.)

- [ ] T4 Collector: `logcollector` (Alloy, or Vector if T1 chose it) with `config.alloy`
  - Files: `infra/logs/compose.yaml` (add `logcollector`, volume `logcollector-data`, read-only mounts for the Docker socket, `/var/log/journal`, `/run/log/journal`, `/etc/machine-id` and the config, `group_add: [${DOCKER_GID}]`), `infra/logs/config.alloy` (container discovery with the `logs.exclude=true` opt-out, fields `source`, `service`, `container`, `stream`; journal source tagged `source=host`; push with Basic Auth from the secret), `docs/stack.md` (digest)
  - Covers: AC-1, AC-4 (mechanism), AC-12, FR-2, FR-3, FR-4, FR-5, FR-8, FR-11, NFR-2, NFR-3, NFR-4
  - Depends on: T3
  - Done when: `docker compose up -d --wait` reports `victorialogs` and `logcollector` healthy; `docker compose config` shows the same hardening set as T3 for `logcollector`, `lab-logs` as its only network, the socket and journal mounts all read-only, no `privileged`, and no other service mounting the socket; an authenticated query to `https://logs.lab.internal/select/logsql/query` for `service:step-ca` and for `service:hello` each returns lines carrying `source=container` and `container`; no existing service's `logging:` block changed (`git diff` over the other `infra/*/compose.yaml` shows none); `yamllint` clean.

- [ ] T5 Marker emitter and smoke script, wired into CI
  - Files: `infra/logs/compose.test.yaml` (`logmark` service on the existing BusyBox pin, prints a unique line passed in by the script; started only by the smoke script), `scripts/logs-smoke.sh`, `scripts/ci/smoke.sh` (guarded `[ -x scripts/logs-smoke.sh ]` call with `dump` on failure, placed before the ingress smoke that restarts the stack)
  - Covers: AC-2, AC-3, AC-4, AC-8, AC-9, AC-10, AC-11, AC-13, AC-15, FR-6, FR-8, FR-9
  - Depends on: T4
  - Done when: `scripts/logs-smoke.sh` exits 0 and shows: (AC-2) `MARK-<uuid>` found within a 60 s poll, and a never-emitted marker makes the poll time out non-zero; (AC-3) `service:logmark` returns it, `service:hello` does not, a window ending before its `_time` returns nothing; (AC-4) `service:step-ca` (or `pki-sample`) and `service:logmark` both return lines; (AC-8) after `up -d --force-recreate logmark` a second marker is found and the first is still queryable; (AC-9) markers written while `logcollector` was stopped, and separately while `victorialogs` was stopped, are found after restart; (AC-10) `curl --cacert` succeeds, the same call without it fails, and a grep over `infra/logs`, `scripts` and READMEs for `-k`/`--insecure`/`--no-check-certificate` finds nothing; (AC-11) 401 without and 200 with credentials on API and UI; (AC-13) after `docker compose down -v`, bootstrap and `up`, the AC-2 query works with no manual step; (AC-15) a client using only the lab DNS resolves `logs.lab.internal` to `LAB_HOST_IPV4` and queries succeed from an internal-only network; `shellcheck` clean; the script removes `logmark` and the client afterwards.

- [ ] T6 Host journal check (AC-5)
  - Files: `scripts/logs-smoke.sh` (host check as a separate function), `infra/logs/config.alloy` (only if T1 findings require adjusting the journal labels)
  - Covers: AC-5, FR-4, FR-5
  - Depends on: T5
  - Done when: `logger -t logs-smoke MARK-HOST-<uuid>` on the host is found by `source:host` plus the marker within 60 s and the result carries `source=host`, while the container marker from T5 carries `source=container`; where T1 showed the runner exposes no readable journal, the check prints a visible skip notice (never a silent pass), the manual steps are what T8 documents, and the PR lists it under Not verified.

- [ ] T7 [P] Static checks: compose validator
  - Files: `scripts/logs-compose-check.sh`, `scripts/ci/smoke.sh` (guarded call next to the other compose checks)
  - Covers: AC-6 (config shows `LOGS_RETENTION`), AC-7, AC-12, FR-7, NFR-3
  - Depends on: T4
  - Done when: over `docker compose config --format json` the script passes for `victorialogs` and `logcollector` (healthcheck, `restart`, `logging.driver`, image pinned by tag and digest, no `latest`, not privileged, `-retentionPeriod` and `-retention.maxDiskSpaceUsageBytes` present); a mutation of each property in a scratch copy (not committed) makes it exit non-zero; `shellcheck` clean.

- [ ] T8 [P] Per-service README and docs check
  - Files: `infra/logs/README.md` (sections *What is collected*, *Searching and filtering* with example LogsQL and `curl --cacert` queries, *Retention* naming `LOGS_RETENTION` and `LOGS_MAX_DISK`, *Disk usage* with the upper bound or how to compute it, *Add or exclude a service* (`logs.exclude=true`), *Host logs* with the manual check, *Troubleshooting*; the documented Docker-socket exception and the two plaintext internal hops; manual LAN-device check), `scripts/logs-docs-check.sh`, `scripts/ci/smoke.sh` (guarded call), `docs/stack.md` consistency
  - Covers: AC-5 (manual check documented), AC-6 (README names the value), AC-7 (heading and bound), AC-14, AC-15 (manual check), FR-12
  - Depends on: T4 (T6 for the final host-log wording)
  - Done when: `scripts/logs-docs-check.sh` passes, and fails in a scratch copy if any of the seven headings or the `LOGS_RETENTION` name is removed; every example query in the README is run once against the T5 stack and returns the documented kind of result; `docs/stack.md` matches the pinned versions; `yamllint` and `shellcheck` clean.

- [ ] T9 Retention enforcement test (nightly)
  - Files: `scripts/logs-test-retention.sh`, `scripts/ci/nightly.sh` (guarded call)
  - Covers: AC-6, FR-7
  - Depends on: T4 (mechanism recorded in T1)
  - Done when: the script starts a throw-away store with the shortest retention proven in T1 on its own volume and network, pushes one entry older than that and one fresh entry, waits the bounded time T1 recorded, and asserts the old entry is not returned and the fresh one is; it removes everything it started and leaves the lab stack untouched; `scripts/ci/nightly.sh` runs it; `shellcheck` clean.

- [ ] T10 Measure, tune and record resource use
  - Files: `infra/logs/compose.yaml` (adjust `mem_limit` if measurements demand), `infra/logs/README.md` (measured idle RSS for the pair and the resulting disk upper bound), `.env.example` (only if a default changes)
  - Covers: AC-7 (bound stated from measurement), NFR-5
  - Depends on: T5, T8
  - Done when: `docker stats --no-stream` after the T5 smoke run and a 5-minute idle period is pasted into the PR; the README states the measured figures next to the ~150 MB target; the store's on-disk size after filling it past `LOGS_MAX_DISK` in a scratch run stays within the documented bound; `scripts/logs-docs-check.sh` and `scripts/logs-compose-check.sh` still pass.

## AC coverage
AC-1: T3, T4 · AC-2: T5 · AC-3: T5 · AC-4: T4, T5 · AC-5: T6, T8 · AC-6: T7, T8, T9 · AC-7: T3, T7, T8, T10 · AC-8: T5 · AC-9: T5 · AC-10: T3, T5 · AC-11: T3, T5 · AC-12: T2, T3, T4, T7 (`gitleaks` runs in CI) · AC-13: T5 · AC-14: T8 · AC-15: T2, T5, T8
