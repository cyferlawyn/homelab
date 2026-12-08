# pki-sample (sample ACME client)

Spec: [001](../../specs/001-internal-ca/spec.md) · Plan: [plan.md](../../specs/001-internal-ca/plan.md)

Reference pattern for any later service that wants a lab certificate. Caddy is used **only as an ACME client and HTTPS server**; the CA is `step-ca`.

## Service

- Image: `caddy:2.11.9-alpine` pinned by digest.
- Networks: `lab-pki` (internal, alias `sample.lab.internal`; the CA's http-01 validation reaches port 80 here) and `lab-edge` (normal bridge, publishes `127.0.0.1:8443 -> 443`).
- The `Caddyfile` points the `acme` issuer at `https://ca.lab.internal:9000/acme/acme/directory` and trusts `pki/certs/root_ca.crt` (mounted read-only). Hostnames come from `CA_HOSTNAME` / `SAMPLE_HOSTNAME`.
- Renewal: Caddy renews automatically when about one third of the lifetime remains (FR-3). Account and certificates persist in the `pki-sample-data` volume.
- Healthcheck: the Caddy admin API answers **and** a certificate exists in storage, so `docker compose up -d --wait` only succeeds once issuance worked.
- Hardening: read-only root FS, `cap_drop: ALL` plus `NET_BIND_SERVICE`, `no-new-privileges`, 128 MiB, pids limit; restart `unless-stopped`; `json-file` logs (10 MiB x 3).

## Verify

```sh
curl --cacert pki/certs/root_ca.crt --resolve sample.lab.internal:8443:127.0.0.1 https://sample.lab.internal:8443
openssl s_client -connect 127.0.0.1:8443 -servername sample.lab.internal \
  -CAfile pki/certs/root_ca.crt -verify_return_error -showcerts </dev/null
```

The second command should exit 0 and present the leaf and the intermediate.

## Using this pattern for another service

Join `lab-pki`, add a network alias for the service name, point an ACME client at the directory URL above, trust `pki/certs/root_ca.crt`, and make sure the CA can reach the client on port 80 (http-01).
