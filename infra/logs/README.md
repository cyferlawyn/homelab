# Logs (centralized log aggregation)

Spec: [005](../../specs/005-log-aggregation/spec.md) · Plan: [plan](../../specs/005-log-aggregation/plan.md) ·
ADR: [0005](../../docs/adr/0005-logs-victorialogs.md)

`victorialogs` (VictoriaLogs, open-source tag) is the log store, query API (LogsQL) and UI. The collector
(`logcollector`) is added by a later task of the spec; this section set covers the store.

## Bootstrap
1. `scripts/logs-bootstrap.sh` creates the random password in the git-ignored `infra/logs/secrets/logs_password`
   (mode 0600, never overwritten) and sets `DOCKER_GID` in `.env`. It is idempotent; `scripts/ci/bootstrap.sh` runs it.
2. Defaults live in `.env.example` (`LOGS_USER`, `LOGS_RETENTION`, `LOGS_MAX_DISK`, `LOGS_NET_SUBNET`, `DOCKER_GID`).
3. `scripts/ingress-render.sh` (spec 003) picks up `infra/logs/ingress.caddy`, `scripts/dns-render.sh` the
   `logs.lab.internal` record; then `docker compose up -d --wait`.

## Store
| Service | Role | Networks |
|---------|------|----------|
| `victorialogs` | Store, LogsQL API and UI (`:9428`, Basic Auth enforced by the store) | `lab-logs` (internal), `lab-backend` (internal) |

No host port is published. The container is `read_only` with `cap_drop: [ALL]`, `no-new-privileges`, a pids and a
memory limit, `restart: unless-stopped` and `json-file` logging (10 MiB x 3). The image has no shell, so the
healthcheck is the binary's own `-healthcheck` (a TCP connect check on `-httpListenAddr`; it does not need credentials).
Plaintext hop (inside an internal network without egress): ingress to `victorialogs` on `lab-backend`.

## Retention
The retention setting is `LOGS_RETENTION` (default `7d`, flag `-retentionPeriod`; the image's minimum is `1d`).
Entries older than it are rejected at ingestion and expired data is deleted in the background. Its companion
`LOGS_MAX_DISK` (default `1GiB`, flag `-retention.maxDiskSpaceUsageBytes`) drops the oldest day partitions when the
data directory would exceed the cap. Change either in `.env` and run `docker compose up -d victorialogs`.
`scripts/logs-test-retention.sh` (nightly) proves enforcement with a throw-away store at the 1d minimum: an entry
three days old is not returned, a fresh one is.

## Disk usage
The store lives in the volume `victorialogs-data`; it survives `down`/`up` and is removed by `down -v`. The disk is
bounded by `LOGS_MAX_DISK` plus headroom for partitions that are still being written; the measured bound is added
with the final task. Docker's own json-file logs add at most 30 MB per container (unchanged). Check usage with
`docker system df -v` or `docker run --rm -v homelab_victorialogs-data:/d busybox du -sh /d`.

## Access and TLS
`https://logs.lab.internal` (UI at `/select/vmui/`, API at `/select/logsql/query`) through the spec 003 ingress, with a
certificate from the lab CA. Basic Auth: user `LOGS_USER`, password in `infra/logs/secrets/logs_password`.
Always verify against the lab root, never disable verification:

Keep the credential in a git-ignored netrc file instead of on the command line:

```bash
umask 077
printf 'machine logs.lab.internal login %s password %s\n' "$LOGS_USER" "$(cat infra/logs/secrets/logs_password)" \
  > infra/logs/secrets/netrc
curl --cacert pki/certs/root_ca.crt --netrc-file infra/logs/secrets/netrc https://logs.lab.internal/select/vmui/
```

Without credentials the store answers `401`; without `--cacert` verification fails. Credentials are only ever
Docker secrets or git-ignored files; `infra/logs/secrets/logs_password.example` is the only tracked file there.

## Checks
- `scripts/logs-compose-check.sh`: static assertions on the resolved compose config (run by `scripts/ci/smoke.sh`).
- `scripts/logs-test-retention.sh`: retention enforcement (run by `scripts/ci/nightly.sh`).
