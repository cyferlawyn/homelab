# Notes 003: T1 spike findings (plan assumptions)

Run against `caddy:2.11.9-alpine@sha256:003a9780…6836f0` and the running step-ca (spec 001), throw-away compose project, `curlimages/curl:8.20.0@sha256:b3f1fb2a51d9…df812a` as client on `lab-edge` (`--connect-to`, `--cacert pki/certs/root_ca.crt`, no `-k`).

| # | Assumption | Result |
|---|------------|--------|
| 1 | `docker network disconnect` + `connect --alias lab-pki ingress` adds aliases without dropping published ports | **Confirmed.** `docker port` shows 80/443 unchanged afterwards; the new alias's http-01 validation succeeded (see 3). |
| 2 | `caddy reload` under a request loop: zero failures **Confirmed.** A 400-request loop against an existing route (new TLS connection each, ~0.05 s apart) ran while the alias was hot-attached and `caddy reload` added a second route: `ok=400 bad=0`; the new route got its certificate from step-ca within seconds. |
| 3 | Global `acme_ca` + `acme_ca_root` get per-name http-01 certificates from step-ca | **DEVIATION. Does not work for `*.lab.internal`.** Caddy adds an automatic *internal* (self-signed "local") policy for names that cannot get a public certificate, and it takes precedence over a global `acme_ca`/`acme_ca_root`/`cert_issuer`. The ingress issued `spike1.lab.internal` from Caddy's local CA, not step-ca. Per-site `tls { issuer acme { dir …; trusted_roots … } }` (the pattern of `pki-sample`) works: certificate from step-ca via http-01. A snippet `(lab_tls) { tls { issuer acme { … } } }` defined in a file under `routes.d/` and `import lab_tls` in each route also works (snippet files are picked up through the `import routes.d/*.caddy` glob when named so they sort first, e.g. `00-lab-tls.caddy`). |
| 4 | Unknown `Host` | HTTPS: handshake fails (`tlsv1 alert internal error`, curl exit 35). HTTP: `301` to `https://<host>/` (never a backend body). Matches the plan; no `respond 421` needed. |
| 5 | `forward_auth` built in | **Confirmed** (`caddy adapt` accepts it in the stock image). |
| 6 | `metrics` on an internal-only listener | **Confirmed.** `:9180 { metrics /metrics }` serves Prometheus text; not published. |

## Deviation to send back as a spec/plan PR
Plan "Caddyfile global options" must not rely on `acme_ca`/`acme_ca_root`. Instead the ingress needs a per-route `tls { issuer acme { dir https://{$CA_HOSTNAME}:9000/acme/acme/directory  trusted_roots /pki/root_ca.crt } }`. Recommended: `scripts/ingress-render.sh` writes a `rendered/routes.d/00-lab-tls.caddy` snippet and route files start with `import lab_tls` (keeps AC-7: the ingress `Caddyfile` stays globals + redirect + import, and routes stay short). Affects T2 (render script), T3 (`Caddyfile`, route files) and the plan text only; no AC changes. The implementation tasks will follow the recommendation above unless the plan PR says otherwise.
