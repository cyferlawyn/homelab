# Plan 011: A healthy lab stays quiet and clean
Status: Approved   ·   Spec: ./spec.md   ·   Issues: #123, #124   ·   ADR: [0007](../../docs/adr/0007-oneshot-free-ca-and-declared-exemptions.md)

## Architecture overview
Three small, independent changes to existing services; no new service, network, port or DNS name.

1. **CA database ownership without a one-shot (#124).** A local image `homelab/step-ca` is derived from the already pinned `smallstep/step-ca` image and only adds the directory `/home/step/db`, owned by the `step` user. A new named volume copies ownership from the image directory on first mount, so `step-ca` can write its database from the first start. `step-ca-init` and the `depends_on` on it are removed. Same pattern as `infra/coredns/Dockerfile` (spec 002).
2. **Self-renewed certificates are labelled, rules key on the label (#123, part 1).** The CA probe job in `infra/step-ca/monitoring.yml` adds a target label `self_renewed="true"` (the CA renews its own 24 h server certificate). The expiry rules select `probe_ssl_earliest_cert_expiry{self_renewed!="true"}`. The metric stays available (dashboards of spec 006 still list the CA endpoint); `ProbeFailed` keeps covering an unreachable or expired CA (an expired certificate fails verification, so `probe_success` drops to 0).
3. **One-shots are declared by a label, `ContainerDown` honours it (#123, part 2).** A Compose service that is meant to run once sets the label `lab.oneshot: "true"`. Telegraf exposes it as the metric label `lab_oneshot` (added to `docker_label_include`). `ContainerDown` ignores a service whose last container carries that label and exited with code 0; a one-shot that exited non-zero, was never started, or any unlabelled service still alerts.

```mermaid
flowchart LR
  subgraph Git["git (versioned)"]
    DF[infra/step-ca/Dockerfile<br/>mkdir /home/step/db as step]
    MY[infra/step-ca/monitoring.yml<br/>ca probe: self_renewed=true]
    RL[infra/monitoring/rules/*.tmpl<br/>label based selectors]
    TG[infra/monitoring/telegraf.conf<br/>+ lab.oneshot label]
  end
  DF -->|build| IMG[homelab/step-ca image]
  IMG --> CA[step-ca<br/>non-root, read_only, cap_drop ALL]
  VOL[(step-ca-db volume<br/>ownership copied from image dir)] --- CA
  CA -->|:9000/health, 24 h cert| BB[blackbox]
  BB -->|probe_*{self_renewed}| PR[Prometheus]
  DK[docker.sock ro] --> TF[Telegraf<br/>lab_oneshot, exitcode]
  TF --> PR
  MY --> PR
  RL --> PR
  PR --> AM[Alertmanager] --> MP[Mailpit]
```

Reuses, does not duplicate: the spec 004 render script (`scripts/monitoring-render.sh`, rules, `promtool` tests), the per-service `monitoring.yml` convention, the spec 002 local-Dockerfile pattern, the `scripts/ci/*` hooks and the docs-check pattern. Nothing in `.github/workflows/` changes.

## Services & images (pinned versions)
| Service | Image | Notes |
|---------|-------|-------|
| `step-ca` | `homelab/step-ca:0.30.2` built from `smallstep/step-ca:0.30.2@sha256:a2b17872915c193259b75a5474c398326f41bd199f0842093e52cf4182bc8270` | Same digest as today; the Dockerfile adds only `RUN mkdir -m 0700 /home/step/db` (runs as the image's default user `step`, who owns `/home/step`). Entrypoint, command, user and file capability unchanged. |
| `step-ca-init` | removed | Its job moves into the image. |
| `telegraf`, `prometheus`, `blackbox` | unchanged | Only config files change. |

No new base image, so no new digest to look up. Verified on the pinned image (Docker 29.10.1, 2026-12-11): Alpine, user `step` (1000), `/home/step` owned by `step`, no `/home/step/db`, `mkdir` present. Dependabot gets a `docker` entry for `/infra/step-ca` (like coredns) so the `FROM` pin keeps being proposed for updates; the compose entry is kept.

## Networks, ports, DNS names
None added or changed. `lab-pki` stays internal; `step-ca` keeps its alias and port 9000/9100. The `ca` probe still goes through `blackbox.mon.lab.internal`.

## Volumes & persistence
- `step-ca-db` stays the same named volume at `/home/step/db`.
- **Fresh clone:** the volume is created empty at first mount and receives the image directory's owner and mode, so the first start works without any one-shot.
- **Existing lab (upgrade):** the volume already holds data owned by `step` (the old one-shot chowned it), so nothing is copied or changed. It is not recreated and needs no wipe. `docker compose up -d` recreates `step-ca` from the new local image (built automatically) and removes the orphaned `step-ca-init` container with `--remove-orphans` (documented in the step-ca README upgrade note; the exited container of an existing lab can also be removed with `docker rm`).
- **Risk handled by a task spike:** copy-up of ownership must be confirmed on Docker Engine (CI) and Docker Desktop/WSL2 (the lab) before the one-shot is deleted (see Risks).

## Secrets & config
No new secrets. Changes are plain config in git: `infra/step-ca/Dockerfile` (new), `infra/step-ca/compose.yaml`, `infra/step-ca/monitoring.yml`, `infra/monitoring/rules/cert-expiry.rules.yml.tmpl`, `infra/monitoring/rules/service-down.rules.yml.tmpl`, `infra/monitoring/telegraf.conf`, their tests under `infra/monitoring/tests/`, READMEs, `.github/dependabot.yml`. Thresholds stay in `.env` (`MON_CERT_WARN_DAYS`, `MON_CERT_CRIT_DAYS`, `MON_DOWN_FOR`); no new variable.

### Declaration conventions (documented in the monitoring README)
| Need | Declared where | Effect |
|------|----------------|--------|
| Certificate that its server renews on a short lifetime | `relabel_configs` in the probe job of `infra/<service>/monitoring.yml` sets `self_renewed: "true"` | Excluded from `CertificateExpiringSoon` and `CertificateExpiryCritical`; still probed, still in `probe_ssl_earliest_cert_expiry` |
| Service that runs once and exits | Compose label `lab.oneshot: "true"` on the service | Exit code 0 does not raise `ContainerDown`; non-zero or missing still does |

No rule expression names a job, instance or service. `ContainerDown` becomes:
`(services seen in the last day) unless (services with a running container) unless (services whose last container has lab_oneshot="true" and exit code 0)`. The exact expression is fixed in the rule test first (T-level), including how Telegraf keeps stale series.

## Security considerations
- `step-ca` keeps: non-root user, `read_only: true`, `cap_drop: [ALL]` plus the existing `NET_BIND_SERVICE` exception, `no-new-privileges`, memory and pid limits. The change removes a root container (`user 0:0` with `CHOWN`), which reduces attack surface (NFR-1).
- The directory is mode `0700`, owned by `step`; no new capability, mount, privileged container or Docker socket use.
- No TLS verification is relaxed: the probe still verifies against the lab root; the label only changes which alerts select the metric. The `ca` probe's expiry blind spot is intended and documented: a failed self-renewal makes the certificate expire, which fails verification and fires `ProbeFailed`.
- A `lab.oneshot` label can silence `ContainerDown` for a clean exit only; a crash or non-zero exit still alerts.

## Observability (metrics, logs, healthchecks)
- `step-ca` healthcheck, restart policy and log driver config are unchanged; the removed container needed none.
- Telegraf's Docker input already emits `docker_container_status_exitcode` and `..._uptime_ns` (confirmed against the running lab 2026-12-11); only the label include list grows.
- No alert for a real failure is removed: reachable CA (`ProbeFailed`), lab certificate expiry, stopped or crash-looping services (`ContainerDown`) and failed one-shots (non-zero exit) all keep firing.

## Test / validation strategy (maps to ACs)
| AC | Validation |
|----|------------|
| AC-1 | `promtool test rules` in `infra/monitoring/tests/cert-expiry.test.yml`: series with `self_renewed="true"` and about 24 h left yields no `CertificateExpiringSoon`/`CertificateExpiryCritical`. |
| AC-2 | Same file: a series without the label below the warning and critical thresholds fires both (existing cases kept). |
| AC-3 | `infra/monitoring/tests/service-down.test.yml` keeps the `ProbeFailed` case for the `ca` probe (series `probe_success{job="ca"}` drops to 0). |
| AC-4 | `service-down.test.yml`: (a) one-shot (`lab_oneshot="true"`, exit code 0, exited) yields no `ContainerDown`; (b) stopped long-running service fires; (c) crash loop (running series flapping with gaps) fires while no container runs; (d) one-shot with non-zero exit fires. |
| AC-5 | New `scripts/monitoring-rules-check.sh` greps the rendered rules and fails on a hard-coded `job=`, `instance=` or `com_docker_compose_service=` value other than a regex-free label selector for `self_renewed` and `lab_oneshot`; run from `scripts/ci/smoke.sh`. Negative test with a temporary bad rule file. |
| AC-6 | New `scripts/hygiene-smoke.sh`, run from `scripts/ci/smoke.sh` after `compose up --wait`: `docker ps -a --filter status=exited --filter label=com.docker.compose.project=<project>` must be empty. |
| AC-7 | `scripts/hygiene-smoke.sh` waits for `MON_DOWN_FOR` plus the longest `for` plus two evaluation intervals, queries `https://prometheus.lab.internal/api/v1/alerts` with `--cacert` (no `-k`) and requires exactly `Watchdog` firing. Alerts that reflect real host conditions (for example `DiskUsageHigh` on a full host disk) can be named in `QUIET_IGNORE` (default empty, documented), which is how a lab owner keeps the check useful locally. |
| AC-8 | `scripts/hygiene-smoke.sh` runs `docker compose down && docker compose up -d --wait`, then `scripts/pki-smoke.sh` (its AC-10 persistence check). |
| AC-9 | `scripts/hygiene-test-upgrade.sh` (nightly via `scripts/ci/nightly.sh`, and runnable on the lab): (1) with a database created and used by a running stack, record the volume's `CreatedAt`, `down` without `-v`, `up --wait`, assert the same `CreatedAt`, healthy `step-ca`, and a previously issued certificate still verifies against the root; (2) pre-create the volume the old way (empty volume chowned by a root one-shot, as the old `step-ca-init` did) and assert the new `step-ca` starts healthy on it. |
| AC-10 | `scripts/hygiene-smoke.sh` inspects `step-ca`: user not 0, `ReadonlyRootfs=true`, `CapDrop` contains `ALL`, no privileged flag, no docker socket bind; the whole project is scanned for privileged containers and socket mounts against the documented exception list (Telegraf, Alloy). |
| AC-11 | Existing `scripts/monitoring-test-alerts.sh` (its modes in `scripts/ci/smoke.sh`) must stay green; run locally before each push. |
| AC-12 | Existing CI lint (`yamllint`, `shellcheck`, `docker compose config -q`, monitoring validators, `gitleaks`); `scripts/pki-check-config.sh` (or the pin check it hosts) is extended so a `FROM` line without a digest fails. |
| AC-13 | `scripts/monitoring-docs-check.sh` gains the headings "One-shot services" and "Self-renewed certificates"; `scripts/pki-docs-check.sh` gains "Database volume" (step-ca README). |

Local verification before each push mirrors CI: `yamllint .`, `shellcheck`, `docker compose config -q`, `scripts/ci/bootstrap.sh`, `scripts/ci/smoke.sh`.

## Alternatives considered & decisions (→ ADR if significant)
Decision recorded in [ADR 0007](../../docs/adr/0007-oneshot-free-ca-and-declared-exemptions.md).
- **Derived image (chosen)** for #124: no extra container, no hardening loss, matches the coredns precedent.
- Remove the one-shot after it ran (script or `compose rm`): not possible with a plain `docker compose up -d --wait`, and the README quick start would need an extra step. Rejected.
- Bind-mounted host directory with host-side `chown`: platform specific (breaks on Windows/Docker Desktop, issue #90), host paths. Rejected.
- Run `step-ca` as root or add `CAP_DAC_OVERRIDE`: loses hardening. Rejected.
- **Label-based exemption (chosen)** for #123: declared with the service, rule has no names. Rejected: hard-coded `job!="ca"` in the expression (violates FR-2 and AC-5), dropping the CA metric via `metric_relabel_configs` (would blind the spec 006 certificate dashboard), a Prometheus rule unit-level silence in Alertmanager (silences expire and hide real alerts).
- One-shots excluded by restart policy: Telegraf does not expose it, so a label is the only declaration visible in the metrics.
- Exempting all one-shots, including failed ones: rejected, because it would remove an alert that fires today for a real failure (NFR-4).

## Risks
- **Copy-up of ownership on Docker Desktop/WSL2** may differ from Docker Engine. Mitigation: first task is a spike on both (fresh volume, non-root write test) before deleting the one-shot; failure goes back as a plan amendment.
- **Stale series in Telegraf** (`expiration_interval = 60s`, series linger after a restart) can make the one-shot exemption flap. Mitigation: write the failing unit test first with realistic stale values; the expression is adjusted against live data as in spec 004 T5.
- **Telegraf reads its config at start:** the new label include needs a Telegraf restart; documented and done by the task.
- **Existing labs keep an exited `step-ca-init` container** until `--remove-orphans`; documented in the upgrade note, and the quiet check would show it as `ContainerDown` until the 1 day window passes. Mitigation: the upgrade note and README tell operators to remove it.
- **`QUIET_IGNORE` could hide a real regression** if abused; default empty, used only in local runs, never in CI.
- **Spec 001 text still describes the init container.** Plan 001 and the step-ca README are updated by the implementation task; the spec itself needs no change because it states the outcome, not the mechanism.
