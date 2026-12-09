# Plan 003: Reverse proxy and TLS ingress for lab services
Spec: ./spec.md   ·   Research: ./research.md (Caddy accepted, binding; per-name certificates over http-01)   ·   Issue: #39   ·   ADR: [0003](../../docs/adr/0003-ingress-caddy.md)

## Architecture overview
One Caddy container (`ingress`) is the only LAN-facing web component. It publishes 80 and 443 on `INGRESS_BIND_ADDR` (the lab host's LAN IP, never a wildcard). For every route it obtains a per-name certificate from step-ca (spec 001) over ACME http-01, redirects HTTP to HTTPS and proxies to the backend over an isolated internal Docker network. Names resolve through CoreDNS (spec 002).

Routes are **per-service files**: each service ships `infra/<service>/ingress.caddy` (one site block). `scripts/ingress-render.sh` collects them into the git-ignored `infra/ingress/rendered/` (like `dns-render.sh` does for DNS), which the ingress mounts read-only. The ingress's own `Caddyfile` never changes when a route is added; it only holds global options, the HTTP catch-all and `import /etc/caddy/routes.d/*.caddy`.

```mermaid
flowchart LR
  subgraph Git["git (versioned)"]
    CF[infra/ingress/Caddyfile<br/>global opts, HTTP redirect, import]
    R1[infra/hello/ingress.caddy]
    R2[infra/ingress-sample/ingress.caddy]
  end
  R1 & R2 --> RS[scripts/ingress-render.sh]
  RS --> RD[infra/ingress/rendered/<br/>routes.d/*.caddy + compose.aliases.yaml<br/>git-ignored]
  subgraph Compose["docker compose"]
    I[ingress: Caddy :80/:443]
    H[hello backend :8080 plain HTTP]
    A[auth-stub :8081]
    CA[step-ca :9000]
    DNS[coredns]
  end
  CF --> I
  RD --> I
  C[LAN client] -->|DNS hello.lab.internal| DNS
  C -->|HTTPS 443 on LAN IP only| I
  I -->|ACME http-01, trusted root| CA
  CA -->|validation :80 via alias on lab-pki| I
  I -->|plain HTTP, lab-backend internal| H
  I -.->|forward_auth demo| A
```

Reuses, does not duplicate: `lab-pki` (step-ca, root from `pki/certs/root_ca.crt`), `lab-edge` (publishing), the DNS records file of spec 002, the Caddy image pin of spec 001, the `scripts/ci/*` hooks.

### Sample name (spec reconciliation)
The spec's ACs use `sample.lab.internal`, but spec 001's `pki-sample` already owns that name (Docker alias, certificate, `records.txt`). FR-9 requires a *separate* backend. The plan therefore serves the new backend as **`hello.lab.internal`**; wherever the spec says "the sample route" it means `hello.lab.internal`. The spec text should be amended in a separate spec PR (CLAUDE.md rule); this plan does not touch spec files.

### Why http-01 needs aliases, and how routes stay config-only
step-ca validates `http://<name>/.well-known/acme-challenge/...`, and lives on the internal `lab-pki` only, so `<name>` must resolve to the ingress there. Compose therefore needs one `lab-pki` alias per route on the ingress. To keep routes declarative:
- `ingress-render.sh` derives the names from the route files and writes the git-ignored `rendered/compose.aliases.yaml`; the top-level `compose.yaml` includes it together with `infra/ingress/compose.yaml` (`include: - path: [a, b]`, merged like `-f`). A fresh `compose up` therefore always has the right aliases.
- `scripts/ingress-reload.sh` (the documented "add a route" action) renders, then for a running ingress hot-attaches the new aliases (`docker network disconnect/connect --alias lab-pki ingress`, which touches only the CA-facing attachment, not the published ports) and runs `caddy reload` (graceful, no dropped connections). No other container is touched.
- This is the one piece the research could not confirm (reload under load; hot alias attach). **T1 is a spike that proves it** before anything depends on it. Fallback if it fails: new names need an ingress container recreate (short outage of all routes); that would break AC-6 and goes back to the spec as a deviation PR, not silently.

## Services & images (pinned versions)
| Service | Image | Notes |
|---------|-------|-------|
| `ingress` | `caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0` | Same pin as `pki-sample` (already in the repo). Stock image, no plugins, no Docker socket. |
| `hello` (sample backend, FR-9) | same Caddy pin | Plain-HTTP `respond` on :8080; an auth stub on :8081 always answers 401 (AC-11). No new image. |
| smoke test client (throw-away, CI only) | `curlimages/curl` – **tag and digest to be looked up and pinned in T6** | Needed for `curl --cacert`; BusyBox `wget` does not verify certificates. Not a compose service. See Not verified in the PR. |
| BusyBox clients | existing pin from `infra/coredns/Dockerfile` | Reused for DNS-only checks. |

Caddy runs as in `pki-sample`: `read_only`, `cap_drop: [ALL]` + `cap_add: [NET_BIND_SERVICE]`, `no-new-privileges`, `mem_limit: 128m`, `pids_limit: 100`, tmpfs `/config` and `/tmp`, json-file log driver (10m x 3), `restart: unless-stopped`.

## Networks, ports, DNS names
| Network | Kind | Members | Purpose |
|---------|------|---------|---------|
| `lab-pki` (existing) | internal | step-ca, pki-sample, **ingress** (aliases per route) | ACME + http-01 validation; no internet |
| `lab-edge` (existing) | bridge | pki-sample, **ingress** | Lets Docker publish the ingress ports |
| `lab-backend` (new) | **internal** | ingress, hello | The only path ingress to backends; plaintext hop (accepted in the spec, documented per route, NFR-2) |
| `lab-dns` (existing) | bridge | coredns | unchanged; CI test clients use it |

Each file declares the networks it uses identically (Compose includes must be self-contained, same as spec 001).

- Ports: `${INGRESS_BIND_ADDR:-127.0.0.1}:80:80` and `:443:443`. Nothing else is published; backends publish no host ports. The Caddy admin endpoint stays on `127.0.0.1:2019` inside the container.
- DNS names (added to `infra/coredns/records.txt`, rendered by `dns-render.sh`): `hello.lab.internal`, `auth-demo.lab.internal` (forward-auth demo, AC-11), plus temporary `route-test.lab.internal` for AC-6 (added by the test and removed again; or committed as a permanent test name, decided in T6).
- Hosts reach the lab at `INGRESS_BIND_ADDR`; it should equal `LAB_HOST_IPV4` (DNS answers) – the render script warns if not.

## Volumes & persistence
- `ingress-data` (named volume) at `/data`: ACME account and issued certificates. Losing it only means re-issuance. Persisting it avoids re-issuing on every `up` (AC-15 relies on it).
- `/config` and `/tmp` are tmpfs. Caddyfile and `rendered/routes.d` are read-only bind mounts, the lab root `pki/certs/root_ca.crt` is mounted read-only at `/pki`.

## Secrets & config
- No secrets. The root certificate is public. The ACME account key lives only in `ingress-data`.
- `.env.example` gains `INGRESS_BIND_ADDR` (LAN IP, default `127.0.0.1`). `.env` stays git-ignored; `infra/ingress/rendered/` is added to `.gitignore` (it holds names only, but follows the spec 002 pattern).
- Caddyfile global options: `acme_ca https://{$CA_HOSTNAME}:9000/acme/acme/directory`, `acme_ca_root /pki/root_ca.crt`, `admin 127.0.0.1:2019`, `metrics`. Per-route snippet shape:
  ```
  hello.lab.internal {
  	reverse_proxy hello:8080
  }
  ```
  The default (no `tls` block) uses the global ACME settings. The route-file convention (first line `<name>.lab.internal {`) is what the render script parses and validates against `records.txt`.
- Unknown hosts (FR-11): HTTPS to a name without a certificate fails the TLS handshake (a refused connection, accepted by AC-8); an explicit `http://` catch-all redirects everything else to HTTPS. If T1 shows another behaviour (e.g. an empty 200), the Caddyfile adds a catch-all `respond 421`. Either outcome is asserted by the smoke check.

## Security considerations
- Only 80/443 on the LAN address; `ss`/`docker port` check in CI (AC-9). Backends are on an internal network with no host ports, so the only path to them is through the ingress.
- Trust: ingress trusts only the lab root for ACME; no `-k` anywhere, and clients in tests use `--cacert`.
- Plaintext ingress-to-backend is limited to `lab-backend` (internal, no egress) and recorded in each route's comment and the README (NFR-2). Backends that support TLS should use `reverse_proxy https://... { transport http { tls_trust_pool file ... } }` – documented, not needed for the sample.
- No Docker socket, no privileged mode. Hardened container flags as above. Admin API is not published; metrics are served on an internal-only listener (not on the LAN, NFR-3).
- Route files are config from the repo (trusted); the render script rejects site addresses outside `*.lab.internal`, so a snippet cannot claim another domain or a wildcard catch-all.
- Forward-auth readiness (FR-10): the `auth-demo` route uses Caddy's `forward_auth` against `hello:8081` (stub, always 401). Real enforcement belongs to the SSO spec. Whether `forward_auth` is built in is verified in T1 (expected yes; research marked it unverified).
- Caddy advisories arrive via image bumps; Dependabot (already watching Docker files per spec 001/002) covers the pin, see T7.

## Observability (metrics, logs, healthchecks)
- Healthcheck (`ingress`): admin API answers **and** a certificate exists in `/data/caddy/certificates` (same pattern as `pki-sample`), so `healthy` means "obtained a cert from the lab CA" (AC-1). `start_period: 30s`.
- `hello` healthcheck: `wget -q -O /dev/null http://127.0.0.1:8080/`. Restart policy `unless-stopped`, log driver config as above on both.
- Logs: Caddy `log` directive to stdout (JSON access log) plus default error log, collected by the json-file driver; `docker compose logs ingress` shows them (AC-12). Spec 005 will ship them later.
- Metrics: Caddy `metrics` served on an internal listener only (e.g. `:9180`, not published) so spec 004 can scrape it on a lab network later. Not required by this spec (NFR-5 "desirable"); verified in T1, dropped silently if unsupported.

## Test / validation strategy (maps to ACs)
All checks live in `scripts/ingress-smoke.sh` (called from `scripts/ci/smoke.sh`), with `scripts/ingress-docs-check.sh` and `scripts/ingress-compose-check.sh` for static checks, and `scripts/ingress-test-renewal.sh` for the slow one (nightly hook). CI bootstrap sets `INGRESS_BIND_ADDR` to the runner IP and runs `ingress-render.sh` (T6). The client is a throw-away container on `lab-dns` that uses `--dns $DNS_BIND_ADDR` (so it resolves through CoreDNS exactly like a LAN client) with the root mounted read-only.

| AC | Validation |
|----|------------|
| AC-1 | `docker inspect -f '{{.State.Health.Status}}' ingress` = `healthy` after `compose up -d --wait`. |
| AC-2 | Client container: `curl --cacert root_ca.crt https://hello.lab.internal` returns 200 with the expected body; no `-k`. Manual second-device check documented in the README. |
| AC-3 | `openssl s_client -verify_return_error -CAfile root_ca.crt -servername hello.lab.internal` exits 0; `x509 -issuer -startdate -enddate` shows the lab intermediate and a valid window. |
| AC-4 | `scripts/ingress-test-renewal.sh` (nightly): rebuild the PKI with a 6 min leaf lifetime (same method as `pki-test-renewal.sh`), poll the served serial/notAfter until it changes before the first notAfter, no manual action. |
| AC-5 | `curl -sI http://hello.lab.internal` yields 308 (or other 3xx) with `Location: https://hello.lab.internal/`. |
| AC-6 | Test writes a temporary `route-test` snippet, runs `ingress-reload.sh`, expects 200 for the new name; before/after `docker inspect` of `.Id` and `.State.StartedAt` of all other containers (including `ingress`) is identical; a background request loop against `hello` during the reload records zero failures. |
| AC-7 | `git diff --name-only` of the route-adding change in the test lists no `infra/ingress/Caddyfile`; the sample route file lives under `infra/hello/`. Static check asserts the Caddyfile contains only globals, the redirect and the `import`. |
| AC-8 | `curl` / `openssl s_client` with an unknown `-servername`/Host (`unknown.lab.internal`): TLS handshake fails, and plain HTTP never returns a route's body (assert 3xx to HTTPS or error, body lacks the hello marker). |
| AC-9 | `docker port ingress` / `ss -lnt` on the runner show 80 and 443 only on `INGRESS_BIND_ADDR`; `docker compose config --format json` shows no `ports` on any service except `ingress`, `coredns`, `pki-sample` (loopback). |
| AC-10 | `infra/ingress/compose.offline-test.yaml` override puts the ingress and a client on internal-only networks (no egress); the sample route is served from the client network and a certificate is issued from step-ca. (Production publishing needs a non-internal network, so this is the equivalent check the spec allows.) |
| AC-11 | Route `auth-demo.lab.internal` with `forward_auth hello:8081` returns 401 through the ingress; `hello.lab.internal` (no forward_auth) still returns 200. |
| AC-12 | After a request to `hello`, `docker compose logs ingress` contains a line with `hello.lab.internal`. |
| AC-13 | `ingress-compose-check.sh` over `docker compose config`: healthcheck, `restart`, `logging.driver`, image pinned by tag and digest, no `latest`, for `ingress` and `hello`; `gitleaks` in CI; `git ls-files` shows only `*.example` for `.env`. |
| AC-14 | `ingress-docs-check.sh`: README headings *Add a route*, *Reload*, *Bootstrap and trust*, *Troubleshooting* exist, plus links from the root docs. |
| AC-15 | `docker compose down && up -d --wait`, then AC-2 and AC-3 again (named volume keeps the cert). |

## Alternatives considered & decisions (→ ADR if significant)
- **Caddy vs Traefik/nginx/HAProxy**: decided in research (128 vs 117/103/101); not reopened. See ADR 0003.
- **Wildcard certificate**: rejected for now (needs a DNS-01 solver for CoreDNS and unverified step-ca support). Per-name http-01 accepted by the owner.
- **Docker labels for routes**: rejected, would need the Docker socket. Files next to each service meet FR-6.
- **Aliases for http-01** vs attaching CoreDNS to `lab-pki` or giving step-ca internet/LAN access: aliases keep `lab-pki` isolated and spec 002's "CoreDNS not on lab-pki" intact.
- **Mount `infra/*/ingress.caddy` directly** vs render-and-copy: directly mounting each file would force edits to the ingress compose per route; the render step mirrors spec 002 and also yields the alias file.
- **Reuse `pki-sample` as the sample backend**: rejected by the owner (separate backend).

## Risks
- Hot-attach of aliases and graceful reload without dropped requests are unverified (research flagged them). Mitigation: T1 spike with the AC-6 loop test; fallback described above, spec change via separate PR.
- Default behaviour for unknown hosts on :80/:443 is unverified; mitigated by explicit catch-all and the AC-8 check.
- `forward_auth` built-in and `metrics` directive availability unverified; T1 checks them; the metrics part is optional.
- Runner-IP binding: CI clients reach the ingress through the host's published port (hairpin). Spec 002 smoke already relies on the same path for DNS.
- The test-client image (curl) is a new pinned dependency with an unresolved digest at plan time (T6 pins it, looked up then).
- Spec drift: `sample.lab.internal` in the spec's ACs vs the `hello.lab.internal` name used here. Needs a small spec amendment PR.
- Ingress is a single point of failure for all web access; acceptable for a single-host lab, `restart: unless-stopped`.
