# Research notes 005: collector spike (task T2)
Spec: ./spec.md · Plan: ./plan.md · Run: 2026-12-10, Docker Desktop 29.10.1 (Linux VM), `grafana/alloy:v1.22.1`, `victoria-logs:v1.55.0`

Candidate A (Alloy: `discovery.docker` + `loki.source.docker` + `loki.source.journal` → VictoriaLogs `/insert/loki/api/v1/push`) was run
against the plan's criteria. Candidate B (Vector) was **not** run because A passed what could be tested.

| Criterion | Result |
|-----------|--------|
| Compose `service` label usable | Pass. `__meta_docker_container_label_com_docker_compose_service` → field `service`; queries `service:emit` return the lines with `source=container`, `container`, `service`. |
| Opt-out label | Pass. A container with `logs.exclude=true` is dropped; its lines are not in the store. |
| Recreated container (new ID) tailed from its first line | Pass. After `docker rm -f` and a new container printing a line immediately at start, that first line was found (discovery refresh interval is set to 5 s). |
| Collector restart resumes without loss (AC-9) | Pass. With `logcollector` stopped, a new container printed a marker; after `docker start logcollector` the marker was found. Positions live in the `logcollector-data` volume. |
| Healthcheck | Pass with `bash` + `/dev/tcp` against `/-/ready` (the image has no `wget`/`curl`, but `bash`). `docker compose up -d --wait` reports `logcollector` healthy. |
| Journal source in the stock image with read-only mounts | **Not verified.** The collector starts and stays healthy with `loki.source.journal`, but Docker Desktop's VM has no systemd journal, so no `source=host` entry could be produced. Verified for real in T4 (AC-5) on a host with a journal. |
| Self-collection (NFR-4) | Pass. `service:logcollector` returns the collector's own lines. |

## Deviations from the plan
- **No `stream` field.** Alloy 1.22's Docker source exposes no stdout/stderr label, so `stream` is not a stored field. The spec has no
  requirement on it; `plan.md` mentions it only as a nicety. Fields are `source`, `service`, `container`, plus `_time` and `_msg`.
- **Capabilities.** The collector runs as root with all capabilities dropped except `DAC_OVERRIDE`, so it can read the 0600 password secret (owned by the invoking user on a CI runner) and write its own data volume (uid 473); `victorialogs` gets `DAC_READ_SEARCH` for the secret.
- **Docker socket group** was `999` on Docker Desktop; on a real Linux host `scripts/logs-bootstrap.sh` takes it from the socket.
