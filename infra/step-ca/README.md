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
3. Never mount it into the stack. It is only needed for intermediate rotation (see "Intermediate rotation" below).

Losing the root key means a new root and re-trusting all clients.

## Intermediate rotation

Use this when the intermediate key may be compromised or the intermediate nears expiry. There is no CRL/OCSP (spec 001, NFR-7), so rotation plus short-lived leaves is the recovery path. The **root certificate does not change**, so no client needs to re-trust anything.

1. Make the offline directory available on this host (`PKI_OFFLINE_DIR`, containing `root_ca.key` and `root_ca_password`).
2. Run `scripts/pki-rotate-intermediate.sh`. It:
   - signs a new intermediate (same subject, new key, `INTERMEDIATE_LIFETIME`) with the root key, mounted read-only into a one-shot container with no network;
   - archives the old certificate and its (still password-encrypted) key under `pki/archive/<timestamp>/`;
   - replaces `pki/certs/intermediate_ca.crt` and `pki/secrets/intermediate_ca_key` and recreates `step-ca`.
3. Remove the offline directory from the host again.
4. Leaf certificates already issued stay valid until they expire (30 days by default). ACME clients pick up the new intermediate at their next renewal. To switch immediately, clear the client's certificate storage and restart it (for `pki-sample`: `docker compose exec pki-sample sh -c 'rm -rf /data/caddy/certificates' && docker compose restart pki-sample`).
5. If the old key was compromised, delete `pki/archive/<timestamp>/` once the leaves have been replaced.

`scripts/pki-smoke.sh` runs this rotation and checks that the root fingerprint is unchanged and that a freshly issued leaf validates against the unchanged `root_ca.crt` through the new intermediate (AC-12).

## Manual one-off certificate

For devices that cannot run an ACME client (appliances, printers). There is deliberately no extra provisioner on the CA; the certificate is signed with the intermediate key in a one-shot container without network access.

```sh
scripts/pki-issue-manual.sh appliance.lab.internal [extra-san ...]
```

- Output: `pki/manual/<name>/cert.crt` (leaf plus intermediate, the chain to serve) and `cert.key` (unencrypted, keep it secret). Both are git-ignored.
- Lifetime is `LEAF_LIFETIME` (30 days by default). There is no automatic renewal: delete the directory, re-issue and reinstall before expiry.
- Check it yourself: `openssl verify -CAfile pki/certs/root_ca.crt -untrusted pki/certs/intermediate_ca.crt pki/manual/<name>/cert.crt`. The script already does this.

`scripts/pki-smoke.sh` issues `appliance.lab.internal` and verifies it against `root_ca.crt` (AC-13).
