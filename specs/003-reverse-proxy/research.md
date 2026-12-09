# Research 003: Reverse proxy and TLS ingress
Spec: ./spec.md   ·   Date: 2026-12-09   ·   Status: Accepted

## Context & constraints
From [spec 003](./spec.md): one Compose service on the LAN address only (FR-1, FR-2); per-service route declarations next to each service, reload-only changes without downtime (FR-6, FR-7, AC-6, AC-7); certificates from the lab CA via ACME with automatic renewal and no `-k` (FR-4, AC-2..4); HTTP→HTTPS redirect (FR-5); unknown hosts never see other content (FR-11); forward-auth possible later (FR-10, AC-11); logs via the log driver, metrics desirable (NFR-5); offline (NFR-6); small footprint (NFR-8); open source (NFR-9). Wildcard certificates are allowed; research picks wildcard or per-name (resolved clarification).

Stack today ([docs/stack.md](../../docs/stack.md)): step-ca 0.30.2 (ACME provisioner; the spec 001 plan uses http-01), Caddy 2.11.9-alpine already used as ACME *client* and HTTPS server in the sample, CoreDNS 1.15.0 for `lab.internal`, BusyBox. No SSO or metrics pipeline exists yet. The constitution also forbids agents mounting the Docker socket and requires pinned images.

## Decision criteria
| # | Criterion | Weight | Why it matters here |
|---|-----------|--------|---------------------|
| 1 | ACME against a private CA, with trusted-root support | 5 | FR-4, AC-3, AC-4 are the core of the capability; the CA is fixed (step-ca). |
| 2 | Per-service route files and reload without downtime | 5 | FR-6, FR-7, AC-6, AC-7 are hard requirements. |
| 3 | Forward-auth readiness | 4 | FR-10 and AC-11 must not block the SSO follow-up. |
| 4 | Security posture of the design (no Docker socket needed, small attack surface) | 4 | NFR-2/3 and the constitution; the ingress is the one LAN-exposed component. |
| 5 | Footprint, packaging and reuse of what the stack already has | 3 | NFR-8; a pinnable official image; fewer new moving parts. |
| 6 | Maintenance health and security track record | 3 | A parser exposed on the LAN needs patches. |
| 7 | Observability (access logs, metrics) | 2 | NFR-5 is "desirable". |
| 8 | License and exit cost | 2 | NFR-9; routes are small text files, so exit is cheap for most tools. |

## Candidates
Access date for all sources: 2026-12-09. GitHub pages did not show release years (footers show 2026), so dates are given as shown and the year is `unverified`. Anything not fetched is `unverified`.

### A. Caddy (already in the stack)
- Go web server and reverse proxy with built-in ACME client. Latest release v2.11.9, 05 Nov; notes list three GHSAs (FastCGI env override, Windows NTFS short names, `go-jose` bump) plus unnumbered fixes; no CVE IDs. [releases](https://github.com/caddyserver/caddy/releases/latest)
- Official image ("Docker Official Image"). The `2.11.9-alpine` tag was not visible on the first tag page; the spec 001 plan already pins it by digest. [Docker Hub](https://hub.docker.com/_/caddy/tags)
- Private CA: `acme_ca` (global option) sets the endpoint; `ca_root` / `trusted_roots` trust a PEM root for the CA endpoint. [tls directive](https://caddyserver.com/docs/caddyfile/directives/tls)
- Default challenges are HTTP and TLS-ALPN, chosen automatically. Wildcards need the DNS challenge and a provider module (community `caddy-dns`), which is not in the stock image. Renewal begins at 1/3 lifetime left (`renewal_window_ratio` 0.3333). [automatic HTTPS](https://caddyserver.com/docs/automatic-https), [tls directive](https://caddyserver.com/docs/caddyfile/directives/tls)
- `forward_auth` delegates to an auth gateway: 2xx continues, anything else goes to the client. The page does not say whether it is built in (`unverified`). [forward_auth](https://caddyserver.com/docs/caddyfile/directives/forward_auth)
- Route snippets via `import <glob>`, graceful `caddy reload`, admin API bind, the `metrics` directive and unknown-host behaviour: all `unverified`; the plan must test them (AC-6, AC-8).
- License Apache-2.0 (general knowledge, `unverified`).

### B. Traefik
- Go reverse proxy with dynamic config providers. Latest release v3.8.1, 07 Dec; notes list three GHSAs under "CVE fixed" (GHSA-h422-c34x-hh7w, GHSA-mr26-95m4-7g93, GHSA-wggr-xpvg-397w). [releases](https://github.com/traefik/traefik/releases/latest)
- Official image ("Docker Official Image"); Linux tags not visible on the fetched page. [Docker Hub](https://hub.docker.com/_/traefik/tags)
- ACME: `caServer` plus `caCertificates` to trust the CA root; HTTP, TLS-ALPN and DNS challenges; wildcards only with DNS-01. [ACME reference](https://doc.traefik.io/traefik/reference/install-configuration/tls/certificate-resolvers/acme/)
- File provider watches a directory and applies changes without restart (`watch` defaults to true); mount the parent directory to avoid broken notifications on renames. [file provider](https://doc.traefik.io/traefik/reference/install-configuration/providers/others/file/)
- Docker provider (labels next to the service) needs the Docker API, by default the socket; the docs warn this is a host-compromise risk and suggest a socket proxy or TLS endpoint. [Docker provider](https://doc.traefik.io/traefik/reference/install-configuration/providers/docker/)
- ForwardAuth middleware and Prometheus metrics are known features, not fetched, `unverified`. License MIT (general knowledge, `unverified`).

### C. nginx with `ngx_http_acme_module`
- Latest mainline release-1.31.11, 09 Dec; notes list six CVEs (use-after-free on request body, TLS 1.3 keepalive crash, overflow with `underscores_in_headers`, `$document_root` disclosure, HTTP/3 OCSP use-after-free, mp4 overflow). Several are in features we would not enable. [releases](https://github.com/nginx/nginx/releases/latest)
- ACME is a separate module (build from the nginx-acme repo or a prebuilt `nginx-module-acme` package); directives carry 0.x versions. Challenges: http-01 and tls-alpn-01. `ssl_trusted_certificate` trusts the CA. Wildcard issuance not documented. Inclusion in the official image is not stated (`unverified`). [ACME module docs](https://nginx.org/en/docs/http/ngx_http_acme_module.html)
- `include conf.d/*.conf` with `nginx -s reload`, `auth_request`, and BSD-2-Clause licensing are general knowledge, `unverified` here.

### D. HAProxy 3.2+
- ACME in 3.2 is **experimental** (needs `expose-experimental-directives`), http-01 only, single-node, renews 7 days before expiry; certificates live in memory unless dumped. [HAProxy 3.2 announcement](https://www.haproxy.com/blog/announcing-haproxy-3-2)
- The GitHub releases page showed no releases, so latest version and date are `unverified`. [releases](https://github.com/haproxy/haproxy/releases/latest)
- Official image, license and per-route include files: `unverified`.

### CA side (applies to all)
step-ca supports http-01, tls-alpn-01 and dns-01 for server certificates; the page does not mention wildcards. [step-ca provisioners](https://smallstep.com/docs/step-ca/provisioners/) (first 100,000 of 105,145 characters read).

## Wildcard vs per-name certificates
Wildcards need DNS-01 in every candidate that supports them. That means a DNS-challenge solver able to write TXT records into CoreDNS (not in the stock Caddy or CoreDNS images) and step-ca wildcard support, which is unverified. Per-name certificates use http-01, which every candidate supports and spec 001 already uses. **Recommendation: per-name certificates via http-01.** Cost: one issuance per route, and the CA must resolve each route name to the ingress on the lab network (a plan item). Wildcards remain an option later.

## Scoring (1–5 per criterion)
| Criterion (weight) | Caddy | Traefik | nginx + acme module | HAProxy |
|--------------------|-------|---------|---------------------|---------|
| 1 Private-CA ACME (5) | 5 | 4 | 3 | 2 |
| 2 Route files + reload (5) | 4 | 5 | 4 | 4 |
| 3 Forward-auth (4) | 5 | 5 | 4 | 3 |
| 4 Security posture (4) | 5 | 3 | 4 | 4 |
| 5 Footprint/reuse (3) | 5 | 4 | 5 | 5 |
| 6 Maintenance/security (3) | 4 | 4 | 3 | 4 |
| 7 Observability (2) | 4 | 5 | 2 | 4 |
| 8 License/exit (2) | 4 | 3 | 4 | 4 |
| **Weighted total (max 140)** | **128** | **117** | **103** | **101** |

Notes:
- Caddy: documented `acme_ca` and `trusted_roots`, already doing ACME against step-ca in the spec 001 sample, same image family, no Docker API needed. Loses a point on route files because snippet import and graceful reload are not yet verified, and on observability/maintenance for unverified metrics and a steady advisory stream.
- Traefik: best dynamic config (file provider needs no reload), but its natural label-based routing requires the Docker socket, which its own docs flag as a host-compromise risk. With the file provider that risk disappears, so the security score is a design-fit penalty, not a hard fail.
- nginx: ACME is a separate 0.x module with no confirmed official-image packaging, and the latest release lists six CVEs.
- HAProxy: ACME experimental and http-01 only, a poor fit for "renew automatically".

## Rejected / out
- HAProxy: ACME is experimental, so AC-4 would rest on an experimental feature.
- nginx + acme module: separate 0.x module, no verified official-image packaging; would need an own image build.
- Envoy, Apache httpd, Nginx Proxy Manager: not evaluated (heavier, UI/database-driven, or no built-in ACME; rationale only, not sourced).

## Recommendation
**Caddy** (stock official image, pinned like the sample), confidence **medium-high**. It already speaks ACME to step-ca in this lab, so the ingress adds no new component family. Direction for the plan (not a decision): publish 80/443 on `${LAN_IP}` only; each service ships a route snippet mounted into a directory the main Caddyfile `import`s, applied with a graceful `caddy reload`; keep the admin endpoint unpublished; add a `forward_auth` example against a stub for AC-11. Traefik (117) is the runner-up; the 11-point gap is a clear but not overwhelming lead, and the main uncertainties (reload without dropped requests, unknown-host behaviour) are testable in the plan.

## What would change this decision
- Reload under load drops requests (AC-6), or an unknown `Host` leaks another site and cannot be configured away: Traefik with the file provider.
- The owner wants labels on the service itself and accepts a Docker socket proxy: Traefik.
- Wildcard certificates become mandatory: both need a DNS-01 solver for CoreDNS; revisit then.

## Risks & exit strategy
- Several Caddy features above are `unverified` (snippet import, reload, metrics, built-in `forward_auth`); the plan must verify them before committing.
- http-01 needs step-ca to reach the ingress by route name on the lab network; the plan must define aliases or DNS for that.
- Caddy advisories ride on image tag updates; track releases.
- Exit: routes are small text snippets and certificates come from the CA via standard ACME, so moving to Traefik or nginx is a mechanical rewrite; clients only see `https://<name>.lab.internal`.

## Owner decisions (2026-12-09, PR #71)
1. Per-name certificates over http-01: **accepted** (wildcards deferred).
2. Reverse proxy: **Caddy selected** (Traefik not preferred despite label-based routing).

The `unverified` items under Risks must still be tested in the plan.
