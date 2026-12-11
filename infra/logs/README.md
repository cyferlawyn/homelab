# Logs (centralized log aggregation)

Spec: [005](../../specs/005-log-aggregation/spec.md) · Plan: [plan](../../specs/005-log-aggregation/plan.md) ·
ADR: [0005](../../docs/adr/0005-logs-victorialogs.md)

`victorialogs` (VictoriaLogs, open-source tag) is the log store, query API (LogsQL) and UI; `logcollector` (Grafana Alloy)
ships container logs into it.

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
The store lives in the volume `victorialogs-data`; it survives `down`/`up` and is removed by `down -v`. The disk is bounded by
`LOGS_MAX_DISK` (default `1GiB`): when the partitions exceed it, the oldest day partitions are deleted. Whole days are the unit,
so the size briefly overshoots the cap. **Upper bound: plan for about twice `LOGS_MAX_DISK`** (about 2 GiB with the defaults),
plus Docker's own json-file logs, at most 30 MB per container (unchanged).

Measured in a scratch run (not the lab store): cap 50 MiB, five day partitions of about 20 MB each, six rounds of ingestion
(about 4 million lines). The store grew to a peak of 98 MB (about 1.9 x the cap) while partitions were being written, deletion of the
oldest days was logged (`scheduled to be deleted because the total size of partitions exceeds -retention.maxDiskSpaceUsageBytes`),
and it settled at 57 MB (cap plus one day). Entries for an already deleted day are skipped. The time limit `LOGS_RETENTION` applies
as well; whichever is hit first wins. Check usage with `docker system df -v` or
`docker run --rm -v homelab_victorialogs-data:/d busybox du -sh /d`.

### Resource use
`docker stats --no-stream` on the two services after the marker emitter had run and the pair had been idle for 5 minutes
(Docker Desktop, 2026-12-11): `victorialogs` 45 MiB (limit 512 MiB, 0.3 % CPU), `logcollector` 148 MiB (limit 256 MiB, 5 % CPU).
Together about 193 MiB, above the ~150 MB target from the plan; Alloy dominates. The limits stay, and the owner revisits the
numbers once the whole stack runs (spec decision).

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

## What is collected
`logcollector` (Grafana Alloy, config in `infra/logs/config.alloy`) lists the running containers through the Docker API, follows
new, recreated and restarted ones automatically (discovery refresh every 5 s) and pushes every line to the store. Existing
services need no change: the json-file log driver stays as it is. Each line carries the fields `source=container`, `service`
(the Compose service name; the container name for non-Compose containers) and `container`, plus `_time` and `_msg`.
The collector's positions live in the volume `logcollector-data`, so a restart resumes where it stopped. Collector and store are
collected like any other service and stay readable with `docker logs`. The host journal is added with `source=host` (see *Host logs*).

## Add or exclude a service
Adding a service needs nothing: start it and its output is collected. To exclude one, give it the label `logs.exclude=true`
(`labels: ["logs.exclude=true"]` in its Compose file) and recreate it.

## Host logs
The collector also reads the host's systemd journal (kernel, `docker.service` and other system units) from the read-only mounts
`/var/log/journal` and `/run/log/journal`. Entries carry `source=host`, `service=<systemd unit>` and `priority`; container lines carry
`source=container`. Auth logs and files outside the journal are out of scope.

Manual check on the lab host (the same one `scripts/logs-smoke.sh` runs when `logger` and a journal are available; otherwise it
prints a `SKIP` notice, never a silent pass):

```bash
logger -t logs-smoke "MARK-HOST-manual-1"
curl --cacert pki/certs/root_ca.crt --netrc-file infra/logs/secrets/netrc https://logs.lab.internal/select/logsql/query   --data-urlencode 'query=source:host "MARK-HOST-manual-1"'
```

The result must contain `"source":"host"`. If the journal is volatile (only `/run/log/journal`) it is still read; if neither directory
exists on the host the collector simply produces no host entries.

## Manual check from a LAN device
On a device that uses the lab DNS and trusts the lab root (see the PKI README), open `https://logs.lab.internal/select/vmui/`, log in
and run `service:step-ca`. The browser must show no certificate warning.

## Collector security
`logcollector` is the only log service with the Docker socket, mounted read-only. A `:ro` socket still grants the full Docker API
(root-equivalent on the host); this is the documented, owner-approved exception to the constitution (spec 005, NFR-2). Mitigations: it
runs with every capability dropped except `DAC_OVERRIDE` (needed for the 0600 password secret and its data volume; all bind mounts are read-only), rootfs read-only, `no-new-privileges`, on the internal
`lab-logs` network only (no egress, no published ports), pinned image, config from git mounted read-only. The journal directories and
`/etc/machine-id` are read-only mounts too. Plaintext internal hop: `logcollector` to `victorialogs` on `lab-logs` (Basic Auth, no egress).

## Searching and filtering
Open `https://logs.lab.internal/select/vmui/` (Basic Auth) and type a LogsQL query, or call the API. The examples assume the netrc
file from *Access and TLS*:

```bash
# all lines of one Compose service
curl --cacert pki/certs/root_ca.crt --netrc-file infra/logs/secrets/netrc https://logs.lab.internal/select/logsql/query   --data-urlencode 'query=service:step-ca' -d limit=20
# a text in one service
curl --cacert pki/certs/root_ca.crt --netrc-file infra/logs/secrets/netrc https://logs.lab.internal/select/logsql/query   --data-urlencode 'query=service:hello error' -d limit=20
# a time window (RFC 3339)
curl --cacert pki/certs/root_ca.crt --netrc-file infra/logs/secrets/netrc https://logs.lab.internal/select/logsql/query   --data-urlencode 'query=service:step-ca' -d start=2026-12-10T00:00:00Z -d end=2026-12-10T12:00:00Z -d limit=20
```

Fields: `service` (Compose service), `container`, `source` (`container`), `_time`, `_msg`. Output is one JSON object per line.

## Troubleshooting
- **No lines at all:** `docker compose ps` must show `logcollector` and `victorialogs` healthy; read `docker logs logcollector`.
- **A service is missing:** it carries the label `logs.exclude=true`, or it started less than ~5 s ago (discovery refresh).
- **401:** wrong user or password; the password is in `infra/logs/secrets/logs_password`, the user is `LOGS_USER`.
- **Certificate error:** pass `--cacert pki/certs/root_ca.crt`; never turn verification off.
- **Lines lost after an outage:** the collector retries for a few minutes; longer store outages drop what Docker's json-file rotation
  (10 MiB x 3 per container) already discarded.
- **Checks:** `scripts/logs-smoke.sh` (parts under `scripts/logs-smoke.d/`, rerun one with `scripts/logs-smoke.sh <part>`; run by `scripts/ci/smoke.sh`) emits a marker from `infra/logs/compose.test.yaml`, finds it,
  recreates the emitter, restarts the collector and the store, and checks Basic Auth, TLS and DNS.

## Checks
- `scripts/logs-compose-check.sh`: static assertions (store and collector) on the resolved compose config (run by `scripts/ci/smoke.sh`).
- `scripts/logs-test-retention.sh`: retention enforcement (run by `scripts/ci/nightly.sh`).
- `scripts/logs-smoke.sh`: end-to-end checks with a marker emitter (run by `scripts/ci/smoke.sh`). It is split into parts under `scripts/logs-smoke.d/` (`search`, `resilience`, `tls-auth`, `network`, `host`, `fresh-volumes`); a failed run names the failed parts, and `scripts/logs-smoke.sh <part>...` reruns only those against the running stack (`--list` shows the ACs per part).
- `scripts/logs-docs-check.sh`: README headings, `LOGS_RETENTION` and the stated disk bound (run by `scripts/ci/smoke.sh`).
