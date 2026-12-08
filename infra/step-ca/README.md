# step-ca (internal CA)

Spec: [001](../../specs/001-internal-ca/spec.md) · Plan: [plan.md](../../specs/001-internal-ca/plan.md) · ADR: [0001](../../docs/adr/0001-internal-ca-step-ca.md)

## Service

`step-ca` runs the online **intermediate** CA with a single ACME provisioner (no SCEP, no JWK).

- Image: `smallstep/step-ca:0.30.2` pinned by digest.
- Network: `lab-pki` (`internal: true`, no egress). No host ports are published. Other services reach it at `https://ca.lab.internal:9000` (Docker alias; override with `CA_HOSTNAME`).
- ACME directory: `https://ca.lab.internal:9000/acme/acme/directory`.
- Persistence: the `step-ca-db` volume holds the issuance database. The root key is never in a volume.
- Hardening: read-only root FS, `cap_drop: ALL` plus `NET_BIND_SERVICE` (the image's `step-ca` binary needs that file capability to exec), `no-new-privileges`, 256 MiB memory limit, pids limit.
- Healthcheck: `step ca health` against `localhost:9000` using the lab root certificate.
- `step-ca-init`: one-shot container (same image, runs as root with only `CHOWN`, no network) that makes the fresh `step-ca-db` volume writable for the `step` user, then exits. `step-ca` waits for it.
- Restart `unless-stopped`; logs use `json-file` (10 MiB x 3).

## Bootstrap

1. `cp .env.example .env` and adjust (lifetimes, `PKI_OFFLINE_DIR`).
2. `scripts/pki-bootstrap.sh` creates the root and intermediate, writes `pki/config/ca.json`, and puts the **root key only** in `PKI_OFFLINE_DIR` (outside the repo).
3. `docker compose up -d --wait`

`pki/` is git-ignored and generated per clone. Compose reads the intermediate key and password from `pki/secrets/` as Docker secrets.

## Root key backup

The root key and its password live in `PKI_OFFLINE_DIR` (`root_ca.key`, `root_ca_password`). After bootstrap:

1. Copy the directory to offline storage (encrypted USB stick or password manager attachment), at least two copies in separate places.
2. Remove it from this host.
3. Never mount it into the stack. It is only needed for intermediate rotation (see spec 001, task T9).

Losing the root key means a new root and re-trusting all clients.
