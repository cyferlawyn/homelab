# Research notes 004 (plan task T1 spike)
Spec: ./spec.md · Plan: ./plan.md · Run date: 2026-12-09

Status: **partial**. Items (1), (2), (4), (5), (6) are verified. Item (3) (cAdvisor) could not be completed; the human decided on Telegraf (see "RESOLVED"). The agent verified (1), (4) and parts of (5); a human verified the rest on Docker Desktop 29.10.1 (Windows, WSL2), where "host" means Docker Desktop's VM. Results are measured unless marked "untested".

## (1) Images resolve; digests
All six names resolve (`docker pull` succeeded on 2026-12-09), including the unverified `quay.io/prometheus/alertmanager` and `quay.io/prometheus/node-exporter`. `mon-tls` reuses the Caddy digest already pinned in `docs/stack.md`/plan.

| Image | Pin |
|-------|-----|
| `quay.io/prometheus/prometheus:v3.16.0` | `@sha256:9332054523223e2ddc18d8101799d54a4a8d823b030c53216f063a6c117773cd` |
| `quay.io/prometheus/alertmanager:v0.35.1` | `@sha256:03d4e362b9948eee910802ddac55f9175b320862a2de1fdef5206c3213875a09` |
| `quay.io/prometheus/node-exporter:v1.13.1` | `@sha256:011e2d12c5bff759b90804bda642664775d7b4b127bf5148539bb82d3f590bb7` |
| `ghcr.io/google/cadvisor:v0.61.1` | `@sha256:4929b70e82079d001d0028b85d6a4dd25ad4666b719455c9542b983489963916` |
| `quay.io/prometheus/blackbox-exporter:v0.30.0` | `@sha256:d3ba6493692667093eba46635d7ab4ea31bc462825572990faac0bb824bdbd95` |
| `axllent/mailpit:v1.34.1` | `@sha256:1c0beb8db617aa61841cfcbb166529a6c246f606059038e3b0bf08d609fbfb3d` |
| `caddy:2.11.9-alpine` | `@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0` |

Command: `docker pull -q <image>` then `docker image ls --digests`. These are the index digests as listed by the local engine; T4/T5 write them into compose files.

## (2) node-exporter on the `lab-mon` gateway: works
`docker network create --internal --subnet 172.31.54.0/24`, then node-exporter v1.13.1 with `--network host --web.listen-address=172.31.54.1:9100`. The gateway address exists as soon as the network exists. A container on the internal network fetched `/metrics`. No FR-2 change needed.

**Exposure finding (document under FR-12):** the listener was **not** reachable from containers on `lab-pki` / `lab-backend` (both internal: "Network is unreachable"), but **was** reachable from a container on the default bridge. "LAN-only" therefore means "not reachable from outside the host"; other non-internal containers on the host can reach it.

## (3) cAdvisor v0.61.1: not verified on this platform
- Without the Docker socket (unprivileged, read-only root mount, `--docker_only=true`) it reports only the host root `/`: no per-container series, no `container_label_com_docker_compose_service`. FR-3 (per Compose service) therefore **needs the socket regardless**, so NFR-3's socket exception from human decision (2) applies even though cAdvisor runs unprivileged.
- With the socket, the Docker factory still fails to register: `unable to create containerd client ... containerd.sock`. Docker 29 uses the containerd image store, so cAdvisor also needs the containerd socket. Docker Desktop's VM does not expose a usable one.
- **Untested:** whether mounting `/run/containerd/containerd.sock` is enough on a real Linux host; the stopped-container expression `time() - container_last_seen{container_label_com_docker_compose_service="hello"} > 60` (`absent_over_time` is the alternative).

## (4) step-ca metrics
Already working: `infra/step-ca/ca.json.tmpl` sets `"metricsAddress": ":9100"` and `infra/step-ca/README.md` records it was verified in spec 001 (`step_ca_x509_signed_total`, `step_ca_uptime_seconds`, plain HTTP on `lab-pki`). **Consequence:** T5 needs no `ca.json.tmpl` change; Prometheus scrapes `step-ca:9100` over `lab-pki` (plaintext, internal; to be listed among the documented plaintext hops) and the `ca` blackbox probe of `https://ca.lab.internal:9000/health` still provides `probe_success{job="ca"}` and the CA certificate expiry. No spec change needed.

## (5) Mailpit v1.34.1: works, with surprises
From `mailpit --help` and a human run:
- Message cap: `-m, --max <n>` (default 500), env `MP_MAX_MESSAGES`.
- Healthcheck: `["CMD", "/mailpit", "readyz"]` is valid (exit 0). The image is minimal (no `wget`/`curl`).
- STARTTLS with a lab-CA leaf (issued with `scripts/pki-issue-manual.sh`) verified against the lab root, chain and hostname. `--smtp-require-starttls` refuses plain SMTP (`530 5.7.0 Must issue a STARTTLS command first`).
- Missing cert files at start: logs `TLS certificate not found or readable` and exits, so `mailpit` must wait for `mon-tls` to be healthy (`depends_on: condition: service_healthy`).
- A message sent over verified STARTTLS was found via `/api/v1/search?query=subject:"..."`. Response keys: `total`, `count`, `messages_count`, `messages_unread`, `start`, `tags`, `messages`.
- `--enable-prometheus 0.0.0.0:9090` serves `mailpit_messages`, `mailpit_smtp_accepted_total`, `mailpit_smtp_rejected_total` etc. Counters lag by a few seconds.
- **`read_only: true` makes Mailpit exit at start** (`[db] open /tmp/mailpit-....db: read-only file system`).
- **Certificate renewal is not picked up.** Replaced cert/key files were not served after 35 s; `SIGHUP` kills the container. Only a restart loads the new certificate.
- Warns without `--allowed-hosts` / `--ui-auth-file`.

## (6) Caddy http-01 for `*.mon.lab.internal`: works
Throw-away Caddy (same pinned image, same `lab_tls` ACME issuer as spec 003, read-only, `cap_drop: ALL` + `NET_BIND_SERVICE`) on `lab-pki` with network aliases `prom.mon.lab.internal` and `am.mon.lab.internal` obtained a certificate per name from step-ca. A client on `lab-pki` got HTTP 200 and `ssl_verify_result=0` against the lab root, without `-k`. These names are not in `infra/coredns/records.txt`.

## Runner-up check (research.md candidate B)
VictoriaMetrics + vmalert does not address the cAdvisor problem (it scrapes the same exporters) and has no size-based retention in the OSS build: `-help` of `victoriametrics/victoria-metrics:v1.158.0` shows `-retentionPeriod` only, no `-retention.maxDiskSpaceUsageBytes`, so AC-8's hard cap would not be met. **Recommendation: keep candidate A (Prometheus + Alertmanager) and Mailpit.** The tool selection is unchanged.

## RESOLVED: container metrics source = Telegraf Docker input
Decided by the human on PR #106 (2026-12-09): Docker Desktop on WSL2 is the default deployment, so cAdvisor is dropped and Telegraf's downsides are accepted. Plan, tasks, research decision 4, ADR 0004 and `docs/stack.md` are amended. Evidence:

**cAdvisor v0.61.1** (see (3)): needs the Docker socket for per-service series even when unprivileged, and on Docker 29 (containerd image store) also the containerd socket plus host mounts (`/`, `/sys`, `/var/lib/docker`, `/dev/disk`). Not working on Docker Desktop; real-Linux behaviour and the `container_last_seen` expression are untested. Native Prometheus metric names.

**Telegraf 1.40.4** (`telegraf:alpine`, digest `sha256:cf86d98a43dc341ef551f0ed9e7d0e77363ef8be1de2fb6de4fb4103fb415da1`) with `[[inputs.docker]]` and `[[outputs.prometheus_client]]`, tested:
- Runs non-root (`--user 100:101 --group-add <docker gid>`), `read_only`, `cap_drop: ALL`, with only the Docker socket mounted read-only. No `/`, `/sys`, `/var/lib/docker`, `/dev/disk` or containerd mounts. The default entrypoint fails with `cap_drop: ALL`; `--user` skips it.
- Per Compose service (label `com.docker.compose.service` via `docker_label_include`): `docker_container_cpu_usage_percent`, `docker_container_mem_usage`, `docker_container_status_restart_count`, `..._pid`, `..._uptime_ns`, `..._exitcode`.
- Stopped containers (`container_state_include` with all states): after `docker stop` a series with `container_status="exited"` and exit code 137 appears; the `running` series disappears after `expiration_interval` (60 s). After restart the stale `exited` series lingers until that interval ends, so alert rules must key on the **absence of the `running` series per service**, not on the presence of an `exited` one.
- Trade-offs: outside the Prometheus ecosystem (different metric names); still root-equivalent on the host through the socket (a read-only bind mount does not restrict the API). A socket proxy limited to read-only container queries would reduce that; **untested**.

## Consequences for T4/T5
- Mailpit: `tmpfs: /tmp` (or a writable `--database` path) because of `read_only: true`; **restart `mailpit` on certificate renewal** (no reload support); `--allowed-hosts` set to the ingress names; healthcheck `/mailpit readyz`; `depends_on` `mon-tls` healthy.
- DNS: add `prom.mon.lab.internal`, `am.mon.lab.internal` (and any other `*.mon.lab.internal` names) to `infra/coredns/records.txt`.
- FR-12: document the node-exporter exposure note from (2).
- NFR-3: Docker socket exception applies to the container metrics source whichever is chosen.
- Container-metrics alert rules key on the absence of the `running` Telegraf series per service (plan, rules).

## Still unverified (T5 checks)
- Prometheus label names for Telegraf (`com_docker_compose_service` assumed), the Telegraf healthcheck command, whether the digest measured on `telegraf:alpine` equals the `1.40.4-alpine` tag, the host-specific Docker socket group id.
- The read-only Docker socket proxy idea for Telegraf (possible hardening follow-up).
- cAdvisor on a real Linux host is no longer pursued.

## Deviations
The spec needs no change (NFR-3 and AC-17 name no tool and allow documented exceptions). The plan, tasks, research decision 4, ADR and stack inventory were amended for Telegraf in this PR at the human's explicit request, instead of a separate PR. T1 stays unticked until the human confirms it is done.
