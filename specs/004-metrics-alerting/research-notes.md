# Research notes 004 (plan task T1 spike)
Spec: ./spec.md · Plan: ./plan.md · Run date: 2026-12-09

Status: **partial**. Items (1), (4) and parts of (5) are verified. Items (2), (3), (6) and the TLS part of (5) need actions the implementer agent may not run (host network, host bind mounts outside the workspace, `openssl`, a throw-away certificate). They are listed under "Open" with the exact commands for a human or a run with those permissions.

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

## (4) step-ca metrics
Already working: `infra/step-ca/ca.json.tmpl` sets `"metricsAddress": ":9100"` and `infra/step-ca/README.md` records it was verified in spec 001 (`step_ca_x509_signed_total`, `step_ca_uptime_seconds`, plain HTTP on `lab-pki`). **Consequence:** T5 needs no `ca.json.tmpl` change; Prometheus scrapes `step-ca:9100` over `lab-pki` (plaintext, internal; to be listed among the documented plaintext hops) and the `ca` blackbox probe of `https://ca.lab.internal:9000/health` still provides `probe_success{job="ca"}` and the CA certificate expiry. No spec change needed.

## (5) Mailpit (partly)
From `mailpit --help` (v1.34.1, no container run needed):
- Message cap: `-m, --max <n>` (default 500), env equivalent `MP_MAX_MESSAGES`. Confirmed.
- SMTP TLS: `--smtp-tls-cert` / `--smtp-tls-key` (STARTTLS), plus `--smtp-require-starttls`. Present. Mailpit logs `TLS certificate not found or readable` and exits when the files are missing at start, so the `mailpit` service must wait for `mon-tls` to be healthy (`depends_on: condition: service_healthy`).
- Readiness: the image has a `mailpit readyz` subcommand, usable as the healthcheck (`["CMD", "/mailpit", "readyz"]`; the exact binary path is to be confirmed on first run). The image is minimal, so no `wget`/`curl` for a healthcheck.
- Metrics: `--enable-prometheus true|<ip:port>` exists, so Mailpit can be scraped directly (via `mon-tls`) instead of probed.
- `--allowed-hosts` exists (Host header allowlist, DNS-rebinding mitigation); T4 should set it to the ingress names.
- Not verified: renewal pickup of rotated certificate files (the flag help does not say; Mailpit may read them only at start), the `/api/v1/search` path and a real STARTTLS handshake with a lab-CA certificate. A throw-away certificate could not be created because the agent was denied `openssl req`.

## Open (need a run with permissions the agent lacks)
- (2) node-exporter on the `lab-mon` gateway address. Needs `network_mode: host`, which the agent rules forbid in this run. Command: `docker network create --internal --subnet 172.31.54.0/24 t1mon`, check `ip -4 -o addr` shows `172.31.54.1`, run node-exporter with `--network host --web.listen-address=172.31.54.1:9100`, then `curl http://172.31.54.1:9100/metrics` and a container on `t1mon` reaching it. If the gateway address is absent, document the fallback and open a spec PR for FR-2.
- (3) cAdvisor unprivileged, with and without the Docker socket, and the stopped-container expression. Needs host bind mounts (`/sys`, `/var/lib/docker`, `/dev/disk`) outside the workspace. Candidate expression to test: `time() - container_last_seen{container_label_com_docker_compose_service="hello"} > 60` (series disappear after cAdvisor's housekeeping; `absent_over_time` is the alternative).
- (5, rest) Mailpit STARTTLS with a lab-CA leaf, certificate renewal pickup, `/api/v1/search?query=...` response shape.
- (6) Caddy obtaining per-name ACME http-01 certificates for `*.mon.lab.internal` with `lab-pki` aliases. Not run; it depends on the full compose stack (T4's `mon-tls`), pattern identical to the spec 003 ingress which is already verified.

## Deviations
None found so far. No spec or plan change is required by the verified items.
