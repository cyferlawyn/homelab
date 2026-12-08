# Plan 001: Internal CA and certificate issuance
Spec: ./spec.md   ·   Research: ./research.md (step-ca accepted, binding)   ·   Issue: #3

## Architecture overview
A two-tier PKI. The **root** is generated once by a bootstrap script on the operator's machine, its key is written **outside the repo** to a directory the operator moves to offline storage, and only the root *certificate* ever reaches the stack. An **online intermediate** (cert + encrypted key, Docker secrets) lets `step-ca` issue 30-day leaf certificates to ACME clients over the internal `lab-pki` network. The sample service (Caddy as ACME *client* only) proves the flow.

```mermaid
flowchart LR
  subgraph Operator["Operator machine (offline root)"]
    BS[scripts/pki-bootstrap.sh<br/>step-cli one-shot]
    RK[(root key<br/>OFFLINE dir, never in repo/volumes)]
  end
  BS --> RK
  BS -->|root_ca.crt, intermediate crt+key, password| SEC[(git-ignored pki/ + Docker secrets)]
  subgraph Compose["docker compose (lab-pki: internal, no egress)"]
    CA[step-ca :9000 TLS<br/>ACME provisioner only]
    S[pki-sample / Caddy ACME client<br/>sample.lab.internal]
    V[(step-ca-db volume)]
  end
  SEC -->|secrets| CA
  CA --- V
  S -->|ACME directory https://ca.lab.internal:9000/acme/acme/directory| CA
  CA -->|http-01 validation :80| S
  U[Client / CI curl --cacert root_ca.crt] -->|HTTPS 8443 via lab-edge| S
```

Flow: bootstrap → `docker compose up -d --wait` → Caddy requests a cert via ACME (http-01 over Docker DNS alias) → serves HTTPS → renews at 1/3 lifetime left (Caddy's default `renewal_window_ratio`, matches FR-3).

## Services & images (pinned versions)
Looked up 2026-12-08 on Docker Hub / GitHub; digests are the multi-arch index digests.

| Service | Image | Role |
|---|---|---|
| `step-ca` | `smallstep/step-ca:0.30.2@sha256:a2b17872915c193259b75a5474c398326f41bd199f0842093e52cf4182bc8270` | Online intermediate CA with ACME provisioner |
| `pki-sample` | `caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0` | Sample ACME client + HTTPS server (FR-10) |
| bootstrap/rotate/manual-issue (one-shot, not a Compose service) | `smallstep/step-cli:0.31.0@sha256:107e8497646c0e7c06cc5b6fd6fa13b5d2001909df6d7da3706b8541ed42bddf` | Creates root/intermediate, signs one-off certs |

**Security pin check (research follow-up):** the two Critical advisories GHSA-h8cp-697h-8c8p (ACME/SCEP bypass, patched v0.29.0) and GHSA-q4r8-xm5f-56gw (SCEP bypass, patched ≥ v0.30.0), plus the Low GHSA-9qq8-cgcv-qmc9 (≥ 0.30.0), are all fixed in **v0.30.2** per the GitHub advisory API (accessed 2026-12-08). 0.30.2 is the newest step-ca image tag. Only the ACME provisioner is configured; SCEP is not enabled. Implementer re-checks advisories before merging the pinning PR. Pinning `step-cli` 0.31.0 against `step-ca` 0.30.2 is intentional (newest of each; CLI only produces standard PEM/X.509).

Files: `infra/step-ca/{compose.yaml,README.md,ca.json.tmpl}`, `infra/pki-sample/{compose.yaml,Caddyfile,README.md}`, `scripts/pki-*.sh`, top-level `compose.yaml` `include:`s both.

## Networks, ports, DNS names
- `lab-pki` – `internal: true` (no egress, satisfies AC-6). Holds `step-ca` and `pki-sample` and is the network later specs attach to for trust/issuance (FR-13).
- `lab-edge` – normal bridge, only `pki-sample` joins, publishes `127.0.0.1:8443→443`. `step-ca` is **not** on it and publishes no ports.
- DNS via Docker aliases on `lab-pki`: `ca.lab.internal`, `sample.lab.internal` (private `.internal` zone per spec; real DNS is a follow-up spec). Hosts testing from the host use `curl --resolve sample.lab.internal:8443:127.0.0.1`.
- ACME challenge: http-01 on `pki-sample:80` (reachable only inside `lab-pki`).

## Volumes & persistence
- `step-ca-db` → `/home/step/db` (issued-cert/ACME database, FR-12, AC-10).
- `pki-sample-data` → Caddy `/data` (account + cert storage, so restarts reuse certs).
- Public files `pki/certs/root_ca.crt`, `intermediate_ca.crt` live in a git-ignored `pki/` dir (generated per clone; no key material).
- The root key is deliberately **not** in any volume.

## Secrets & config
- Docker secrets from git-ignored files: `intermediate_ca_key` (password-encrypted PEM), `ca_password` (`pki/secrets/…`). Committed: `*.example` placeholders and `.env.example` (lifetimes, hostnames). `.gitignore` gains `pki/`, `pki-offline/`.
- Root key output dir is chosen by `PKI_OFFLINE_DIR` (default `$HOME/lab-pki-offline`, must be outside the repo; the script refuses a path inside the working tree).
- `ca.json` rendered by bootstrap from `ca.json.tmpl` + `.env` (contains no secrets; passes only paths to secrets). Key settings: ACME provisioner `acme` only, `claims.defaultTLSCertDuration` = `LEAF_LIFETIME` (default 720h), `dnsNames` = `ca.lab.internal`, TLS on :9000.
- Lifetimes (FR-7): root `87600h`, intermediate `43800h`, leaf `720h`, all `.env`-configurable.

## Security considerations
- Root key only exists inside the one-shot bootstrap/rotation container and then in the operator's offline dir; backup steps documented in `infra/step-ca/README.md` (FR-6). Day-to-day issuance uses the intermediate only (NFR-1).
- CA is reachable only on `lab-pki`; no host port. CA API is TLS (NFR-2).
- Container hardening: non-root user from the image, `read_only: true` root FS with tmpfs where needed, `cap_drop: [ALL]`, `no-new-privileges`.
- No revocation (NFR-7): recovery = short leaf life + intermediate rotation (`scripts/pki-rotate-intermediate.sh`, root key mounted temporarily from offline dir into a one-shot container; root cert unchanged for clients, FR-8).
- Manual one-off certs (FR-14): `scripts/pki-issue-manual.sh` uses `step certificate create --ca/--ca-key` with the intermediate secret in a one-shot container. Deliberately **no** JWK/other provisioner, to keep the advisory-prone provisioner surface minimal.
- Residual risk: the intermediate key is online; mitigated by password encryption, internal-only network, short leaf life.

## Observability (metrics, logs, healthchecks)
- Healthcheck `step-ca`: `step ca health --ca-url https://localhost:9000 --root /home/step/certs/root_ca.crt` (interval 10s, retries, start_period). `pki-sample`: `wget --no-check-certificate -q -O /dev/null https://localhost/` fallback to HTTP `:80` redirect (final form decided at implementation; must not require `-k` in the AC-2 test itself).
- Restart `unless-stopped`; logging `json-file` with `max-size: 10m`, `max-file: 3`; ACME issuance/renewal appear in container logs (NFR-4). `docker compose logs step-ca` shows order/finalize events.
- Metrics: desirable only (owner decision in research). Whether `metricsAddress` exposes Prometheus metrics in 0.30.2 is **unverified**; left as an optional task, not a v1 requirement.
- Resource-sane defaults: `mem_limit: 256m` (CA), `128m` (sample), `pids_limit`.

## Test / validation strategy (maps to ACs)
All checks live in `scripts/pki-smoke.sh` (shellcheck-clean) called by the CI `smoke` job; manual checks are listed in the README.

| AC | Validation |
|---|---|
| AC-1 | CI: `docker compose up -d --wait`; assert `docker inspect -f '{{.State.Health.Status}}'` = `healthy` for `step-ca`. |
| AC-2 | CI: `curl --cacert pki/certs/root_ca.crt --resolve sample.lab.internal:8443:127.0.0.1 https://sample.lab.internal:8443` succeeds, no `-k`. |
| AC-3 | CI: `openssl s_client -connect … -servername sample.lab.internal -CAfile root_ca.crt -verify_return_error -showcerts` exit 0; count of certs presented ≥ 2 and issuer of leaf = intermediate subject. |
| AC-4 | CI: `openssl x509 -noout -startdate -enddate` on leaf/intermediate/root; assert 30 d / 5 y / 10 y (±1 day). Second run with `LEAF_LIFETIME=…` changed and the leaf asserted to differ. |
| AC-5 | CI (nightly/optional job due to duration): stack with `LEAF_LIFETIME=6m` (`minTLSCertDuration` lowered in the test config); poll leaf serial/notAfter, assert change within the lifetime and before the first notAfter. |
| AC-6 | CI: assert `docker network inspect lab-pki` has `Internal=true` and that `docker exec step-ca wget -T3 https://example.com` fails; certificate issued for `sample.lab.internal` (not publicly resolvable). |
| AC-7 | CI: `scripts/pki-check-root-key-absent.sh` computes the root key's public-key fingerprint during bootstrap (offline dir is outside the repo), then asserts no matching key in `git ls-files`/working tree, in `docker volume` contents (via one-shot mount), or in `docker exec step-ca`/`pki-sample`; and `openssl verify -CAfile root_ca.crt intermediate_ca.crt` passes. |
| AC-8 | CI: `scripts/pki-docs-check.sh` greps the README for headings Linux, macOS, Windows, iOS, Android, Firefox, Containers; `step ca root` / `curl -k …/roots.pem` documented export verified against `root_ca.crt`; reviewer follows one platform manually. |
| AC-9 | CI gitleaks (exists); `git ls-files` check for `*.key`, `*password*` non-`.example`. |
| AC-10 | CI: record root fingerprint + leaf serial, `docker compose down && up -d --wait`, assert same root fingerprint and leaf still verifies. |
| AC-11 | CI: `docker compose config` + script asserting `healthcheck`, `restart`, `logging`, and `@sha256` pin on every service; yamllint. |
| AC-12 | CI: `scripts/pki-rotate-intermediate.sh` run in the smoke job (root key from the temporary offline dir); restart CA, force new leaf (`docker compose restart pki-sample` after clearing its storage), assert it verifies against the unchanged root. README documents it. |
| AC-13 | Manual documented check + CI where cheap: `scripts/pki-issue-manual.sh appliance.lab.internal` then `openssl verify -CAfile root_ca.crt`. |

## Alternatives considered & decisions
- CA tool: step-ca per `research.md` → [ADR 0001](../../docs/adr/0001-internal-ca-step-ca.md).
- Root key handling (offline dir outside repo + import) and `step-cli` one-shot vs. `DOCKER_STEPCA_INIT_*` auto-init → ADR 0001. Auto-init generates the root inside the CA container, which violates FR-6, so it is rejected.
- Sample ACME client: Caddy (small, built-in ACME client with 1/3 renewal default) vs. certbot/lego sidecar. Caddy chosen; it is a client only, not the Caddy PKI evaluated in research.
- Manual path via extra JWK provisioner (rejected: larger attack surface) vs. one-shot offline signing (chosen).

## Risks
- step-ca ACME/provisioner advisory class: pinned fixed version, ACME-only, internal network; watch advisories (Dependabot/Renovate follow-up).
- Slow upstream release cadence; exit path in research.md.
- `ca.json` option names (`claims`, `minTLSCertDuration`, `metricsAddress`) and http-01 over Docker aliases are from the research docs, not yet exercised – implementer's first task validates them; deviations go back to the spec/plan via a separate PR.
- AC-5 takes minutes: run as a separate/nightly CI job.
- GitHub-hosted CI cannot test real client devices (AC-8 manual part).
- `step-cli` 0.31.0 with `step-ca` 0.30.2 version skew: low risk (file formats only).

## NEEDS CLARIFICATION
None.
