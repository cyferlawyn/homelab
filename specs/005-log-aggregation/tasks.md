# Tasks 005: Centralized log aggregation
Spec: ./spec.md · Plan: ./plan.md · Research: ./research.md · ADR: [0005](../../docs/adr/0005-logs-victorialogs.md) · Issue: #41
Legend: [ ] todo · [x] done · [P] parallelizable (no dependency on sibling [P] tasks)

Prerequisite: specs 002 (DNS) and 003 (ingress, `lab_tls`, `lab-backend`, `hello` sample) are implemented; this is a spec decision. Every task keeps CI green: the first logs `compose.yaml` include (T1) ships with its `scripts/ci/bootstrap.sh` change; `scripts/ci/smoke.sh` and `scripts/ci/nightly.sh` are extended only when the script they call exists, each call guarded with `[ -x … ]` like the existing hooks. No task touches `.github/workflows/`.

Sizing: 4 tasks, each a runnable vertical slice that carries its own checks, README section and `docs/stack.md` entry. The former throw-away spike, scaffolding, static-check, docs, retention-test and tuning tasks are folded into the slice that introduces the behaviour they check. Assumptions from the plan's spike table are verified inside the task that first depends on them; any deviation that affects spec or plan goes back as a separate spec/plan PR, never a silent drift.

- [x] T1 Log store, end to end: `victorialogs` behind the ingress, with retention and its checks
  - Files: `.gitignore` (ignore `infra/logs/secrets/*` except `*.example`), `.env.example` (`LOGS_USER=lab`, `LOGS_RETENTION=7d`, `LOGS_MAX_DISK=1GiB`, `LOGS_NET_SUBNET=172.31.55.0/24`, `DOCKER_GID`), `infra/logs/secrets/logs_password.example`, `scripts/logs-bootstrap.sh` (random password into `infra/logs/secrets/logs_password` if absent, mode 0600; sets `DOCKER_GID` in `.env` from the socket's group if unset; idempotent), `infra/coredns/records.txt` (add `logs.lab.internal`), `infra/logs/{compose.yaml,ingress.caddy}`, `compose.yaml` (`include:` of `infra/logs/compose.yaml`), `scripts/ci/bootstrap.sh` (append: logs defaults into the CI `.env`, call `scripts/logs-bootstrap.sh` before `compose up`), `scripts/logs-compose-check.sh` (validator over `docker compose config --format json`) and its guarded call in `scripts/ci/smoke.sh`, `scripts/logs-test-retention.sh` and its guarded call in `scripts/ci/nightly.sh`, `infra/logs/README.md` (store, retention, disk usage, access and TLS sections), `docs/stack.md` (image tag and digest), `specs/005-log-aggregation/research-notes.md` (only if spike findings deviate from the plan)
  - Covers: AC-1 (store), AC-6, AC-7, AC-10, AC-11, AC-12, AC-14 (sections written so far), AC-15 (name), FR-1, FR-7, FR-9, FR-10, NFR-1, NFR-2, NFR-3, NFR-6
  - Depends on: the spec 003 ingress
  - Done when:
    - `scripts/logs-bootstrap.sh` run twice creates the secret once and leaves it unchanged; `git check-ignore infra/logs/secrets/logs_password` matches and `git ls-files infra/logs` lists only `*.example` for credentials.
    - After `scripts/ci/bootstrap.sh`, `docker compose up -d --wait` reports `victorialogs` healthy; `scripts/logs-compose-check.sh` passes (healthcheck working with `-httpAuth.*` on and the password read from the Docker secret, restart policy, json-file logging with limits, image pinned `tag@sha256` open-source tag, no `latest`, `read_only`, `cap_drop: [ALL]`, `no-new-privileges`, `pids_limit`, `mem_limit`, no `ports`, not privileged, `-retentionPeriod=${LOGS_RETENTION:-7d}` and `-retention.maxDiskSpaceUsageBytes=${LOGS_MAX_DISK:-1GiB}` present); a mutation of each checked property in an uncommitted scratch copy makes it exit non-zero.
    - `docker network inspect` shows `Internal=true` for `lab-logs`; a throw-away pinned client with the lab root (`--dns $DNS_BIND_ADDR`, no `-k`) gets 200 from `https://logs.lab.internal/select/vmui/` with credentials, 401 without, and a verification failure without `--cacert`.
    - `scripts/logs-test-retention.sh` (also run by `scripts/ci/nightly.sh`) starts a throw-away store with the shortest retention accepted by the image on its own volume and network, pushes an old and a fresh entry, waits the bounded time, asserts only the fresh one is returned and cleans up; the lab stack is untouched.
    - `scripts/pki-smoke.sh`, `scripts/dns-smoke.sh` and the ingress smoke still pass; `shellcheck` and `yamllint .` clean.

- [x] T2 Collector: `logcollector` ships container logs into the store
  - Files: `infra/logs/compose.yaml` (add `logcollector`, volume `logcollector-data`, read-only mounts for the Docker socket, `/var/log/journal`, `/run/log/journal`, `/etc/machine-id` and the config, `group_add: [${DOCKER_GID}]`), `infra/logs/config.alloy` (container discovery with the `logs.exclude=true` opt-out, fields `source`, `service`, `container`, `stream`; journal source tagged `source=host`; push with Basic Auth from the secret), `scripts/logs-compose-check.sh` (extend to `logcollector`), `infra/logs/README.md` (what is collected, add or exclude a service, the documented Docker-socket exception and the two plaintext internal hops), `docs/stack.md` (image tag and digest), `specs/005-log-aggregation/research-notes.md` (spike results and deviations, only if any)
  - Covers: AC-1, AC-4 (mechanism), AC-12, FR-2, FR-3, FR-4 (mechanism), FR-5, FR-8 (mechanism), FR-11, NFR-2, NFR-3, NFR-4
  - Depends on: T1
  - Done when:
    - The plan's spike criteria are recorded with commands and results for Alloy (`discovery.docker` + `loki.source.docker` + `loki.source.journal` → VictoriaLogs): Compose `service` label usable, a force-recreated container is tailed from its first line, a collector restart resumes without loss, the journal source works in the stock image with read-only mounts, `/-/ready` usable as healthcheck. If Alloy fails, Vector is run against the same criteria; if both fail the result goes back as a plan-amendment PR, not silently.
    - `docker compose up -d --wait` reports `victorialogs` and `logcollector` healthy; `scripts/logs-compose-check.sh` passes for both; `lab-logs` is the collector's only network; socket and journal mounts are read-only; no other service mounts the socket.
    - An authenticated query to `https://logs.lab.internal/select/logsql/query` for `service:step-ca` and for `service:hello` each returns lines carrying `source=container` and `container`.
    - No existing service's `logging:` block changed (`git diff` over the other `infra/*/compose.yaml` shows none); `yamllint` and `shellcheck` clean.

- [x] T3 Smoke script: marker emitter, search, recreate and restart resilience, wired into CI
  - Files: `infra/logs/compose.test.yaml` (`logmark` service on the existing BusyBox pin, prints a unique line passed in by the script; started only by the smoke script), `scripts/logs-smoke.sh`, `scripts/ci/smoke.sh` (guarded `[ -x scripts/logs-smoke.sh ]` call with `dump` on failure, placed before the ingress smoke that restarts the stack), `infra/logs/README.md` (searching and filtering with example LogsQL and `curl --cacert` queries; troubleshooting)
  - Covers: AC-2, AC-3, AC-4, AC-8, AC-9, AC-10, AC-11, AC-13, AC-14 (sections written so far), AC-15, FR-6, FR-8, FR-9
  - Depends on: T2
  - Done when: `scripts/logs-smoke.sh` exits 0 and shows:
    - (AC-2) `MARK-<uuid>` found within a 60 s poll, and a never-emitted marker makes the poll time out non-zero.
    - (AC-3) `service:logmark` returns it, `service:hello` does not, a window ending before its `_time` returns nothing.
    - (AC-4) `service:step-ca` (or `pki-sample`) and `service:logmark` both return lines.
    - (AC-8) after `up -d --force-recreate logmark` a second marker is found and the first is still queryable.
    - (AC-9) markers written while `logcollector` was stopped, and separately while `victorialogs` was stopped, are found after restart.
    - (AC-10) `curl --cacert` succeeds, the same call without it fails, and a grep over `infra/logs`, `scripts` and READMEs for `-k`/`--insecure`/`--no-check-certificate` finds nothing.
    - (AC-11) 401 without and 200 with credentials on API and UI.
    - (AC-13) after `docker compose down -v`, bootstrap and `up`, the AC-2 query works with no manual step.
    - (AC-15) a client using only the lab DNS resolves `logs.lab.internal` to `LAB_HOST_IPV4` and queries succeed from an internal-only network.
    - The script removes `logmark` and the client afterwards; every README example query is run once and returns the documented kind of result; `shellcheck` and `yamllint` clean.

- [ ] T4 Host logs, README completion and measured resource bound
  - Files: `scripts/logs-smoke.sh` (host check as a separate function), `infra/logs/config.alloy` (only if the host-journal findings require adjusting labels), `infra/logs/README.md` (remaining sections: host logs with the manual check, retention and disk bound from measurement, manual LAN-device check; all seven headings), `scripts/logs-docs-check.sh` and its guarded call in `scripts/ci/smoke.sh`, `infra/logs/compose.yaml` (adjust `mem_limit` only if measurements demand), `.env.example` (only if a default changes), `docs/stack.md` (consistency)
  - Covers: AC-5, AC-6 (README names the value), AC-7 (bound stated from measurement), AC-14, AC-15 (manual check documented), FR-4, FR-5, FR-12, NFR-5
  - Depends on: T3
  - Done when:
    - `logger -t logs-smoke MARK-HOST-<uuid>` on the host is found by `source:host` plus the marker within 60 s and carries `source=host`, while the container marker from T3 carries `source=container`; if the CI runner exposes no readable journal the check prints a visible skip notice (never a silent pass) and the PR lists it under Not verified with the manual steps from the README.
    - `scripts/logs-docs-check.sh` passes, and fails in a scratch copy if any of the seven required headings or the `LOGS_RETENTION` name is removed.
    - `docker stats --no-stream` after the T3 smoke run and a 5-minute idle period is pasted into the PR; the README states the measured figures next to the ~150 MB target; the store's on-disk size after filling it past `LOGS_MAX_DISK` in a scratch run stays within the documented bound.
    - `scripts/logs-compose-check.sh` still passes; `docs/stack.md` matches the pinned versions; `yamllint` and `shellcheck` clean.

## AC coverage
AC-1: T1, T2 · AC-2: T3 · AC-3: T3 · AC-4: T2, T3 · AC-5: T4 · AC-6: T1, T4 · AC-7: T1, T4 · AC-8: T3 · AC-9: T3 · AC-10: T1, T3 · AC-11: T1, T3 · AC-12: T1, T2 (`gitleaks` runs in CI) · AC-13: T3 · AC-14: T1, T3, T4 · AC-15: T1, T3, T4
