# Research 001: Internal CA and certificate issuance
Spec: ./spec.md   ·   Date: 2026-12-08   ·   Status: Accepted (step-ca)

All sources accessed 2026-12-08. Web content was treated as untrusted data; only facts were extracted. Anything not verified is marked `unverified`.

## Context & constraints
- `docs/stack.md` is empty, so nothing is already chosen. The CA is the first component and must not force later choices.
- Spec 001 key requirements: ACME for Compose services with unattended renewal at ~1/3 lifetime left (FR-2, FR-3); fully offline (FR-4); **two-tier with root key absent from the running host after bootstrap** (FR-5, FR-6, NFR-1); configurable lifetimes, defaults 10y / 5y / 30d (FR-7); intermediate rotation under an unchanged root (FR-8); CLI path for one-off certs (FR-14); state persists (FR-12); healthcheck, logs, pinned image (NFR-3, AC-11); metrics desirable (NFR-4). No revocation in v1 (NFR-7).
- Constitution: Docker Compose, pinned versions, Docker secrets, small footprint, reproducible bootstrap.

## Decision criteria
| # | Criterion | Weight | Why it matters here |
|---|-----------|--------|---------------------|
| C1 | ACME server + unattended renewal (FR-2/3/10) | 20 | Core capability; non-ACME-only tools would need extra glue. |
| C2 | Two-tier / offline root, intermediate rotation, configurable lifetimes (FR-5..8, AC-4/7/12) | 20 | Most distinctive and hardest requirement; drives the security model. |
| C3 | Compose fit and operational simplicity / footprint | 15 | Homelab, one operator, "nobody writes code by hand"; bootstrap must be reproducible (NFR-5). |
| C4 | License and openness | 10 | Must be open source and usable without a commercial tier. |
| C5 | Security track record / posture | 10 | It is the root of trust. |
| C6 | Maintenance health | 10 | Needs to be patched for years. |
| C7 | Observability (logs, metrics) | 5 | NFR-4 says metrics are only desirable. |
| C8 | Manual CLI path and exit cost (FR-14) | 10 | One-off certs must be possible; standard PEM/X.509 output keeps migration cheap. |

## Candidates

### 1. step-ca (Smallstep `certificates`)
- License Apache-2.0; repo not archived, last push 2026-12-07, ~9.1k stars ([GitHub API](https://api.github.com/repos/smallstep/certificates)).
- Latest release v0.30.2, 2026-03-23 ([releases API](https://api.github.com/repos/smallstep/certificates/releases/latest)). Last release is ~8.5 months old although commits continue; flagged as a mild maintenance signal.
- Image `smallstep/step-ca`, Alpine based, 10M+ pulls, init via `DOCKER_STEPCA_INIT_*` incl. `_PASSWORD_FILE` (Docker secret) and `_ACME`; can import an existing root/intermediate from `/run/secrets` ([Docker Hub](https://hub.docker.com/r/smallstep/step-ca)). Importing an externally generated PKI matches the offline-root flow.
- Docs: any ACMEv2 client; root offline plus online intermediate is the designed model; single-tier is not supported; no EAB; HA concurrency limits; provisioners incl. OIDC (Keycloak, Dex) for later SSO integration; X.509 templates ([step-ca docs](https://smallstep.com/docs/step-ca/)). The same page says there is no issuance history or metrics support; whether Prometheus metrics can be enabled is `unverified` here.
- Security advisories: four published, including two **Critical** (GHSA-h8cp-697h-8c8p "Authorization Bypass in ACME and SCEP Provisioners", 2025-12-03; GHSA-q4r8-xm5f-56gw SCEP provisioner bypass, 2026-03-19), one Moderate, one Low ([advisories](https://github.com/smallstep/certificates/security/advisories)). Fixed versions: `unverified` (v0.30.2 was released after the second one, but this was not confirmed). The plan must pin a version confirmed to contain both fixes. We only use the ACME provisioner; SCEP stays disabled.
- Step CLI (`step certificate create/sign`, `step ca certificate`) covers FR-14 (`unverified` beyond the docs' statements; to be confirmed in the plan).

### 2. Caddy built-in PKI + `acme_server`
- License Apache-2.0 (`unverified` via API in this run; widely documented); latest release v2.11.9, 2026-11-05 ([releases API](https://api.github.com/repos/caddyserver/caddy/releases/latest)).
- Embedded RFC 8555 server; default leaf lifetime 12h, must be < renewal_window_ratio × intermediate lifetime; CA configured through global `pki` options; the on-disk DB allows one process only ([acme_server docs](https://caddyserver.com/docs/caddyfile/directives/acme_server)).
- The page does not document an offline root workflow or importing an externally generated root/intermediate: `unverified`. Caddy generates and holds the root itself, which conflicts with FR-6 unless that can be avoided. No documented CLI for one-off leaf certificates.
- Official image: `unverified` here (not looked up).

### 3. OpenBao PKI secrets engine (Vault fork)
- License MPL-2.0; last push 2026-12-04; latest v2.7.3, 2026-11-19 ([repo API](https://api.github.com/repos/openbao/openbao), [releases API](https://api.github.com/repos/openbao/openbao/releases/latest)).
- PKI docs link a "Troubleshooting ACME" guide, which implies ACME issuance exists; the page itself does not confirm it, and ACME prerequisites are `unverified` ([PKI docs](https://openbao.org/docs/secrets/pki/)). Root/intermediate quick-start guides exist (same page). Full PKI feature set (roles, TTLs, CRL/OCSP).
- Needs initialisation and unsealing and a policy/role configuration: a heavy operational model for a single CA.
- Image details and CVE history: `unverified`.

### 4. CFSSL (Cloudflare)
- License BSD-2-Clause; last push 2026-11-19; latest v1.7.2, 2026-11-19 ([repo API](https://api.github.com/repos/cloudflare/cfssl), [releases API](https://api.github.com/repos/cloudflare/cfssl/releases/latest)).
- ACME server support: none found in this research (`unverified`; absence of evidence). It is a signing toolkit/API; automated renewal would need extra glue.
- Image and CVEs: `unverified`.

### 5. EJBCA Community Edition (Keyfactor)
- License LGPL-2.1; last push 2026-12-04; latest r9.6.3, 2026-09-15 ([repo API](https://api.github.com/repos/Keyfactor/ejbca-ce), [releases API](https://api.github.com/repos/Keyfactor/ejbca-ce/releases/latest)).
- ACME is labelled "Enterprise" in the docs ([EJBCA ACME docs](https://docs.keyfactor.com/ejbca/latest/acme)); the page does not mention Community Edition explicitly, so unavailability in CE is likely but not confirmed.
- Java application server plus database: large footprint. Image and CVEs: `unverified`.

### Also considered
- Pebble: its own description says it is a test server "not intended for production use" ([repo API](https://api.github.com/repos/letsencrypt/pebble)).
- Boulder, Dogtag: not investigated; known to be built for large public or enterprise deployments (`unverified`).

## Scoring (1–5 per criterion)
| Criterion (weight) | step-ca | Caddy PKI | OpenBao PKI | CFSSL | EJBCA CE |
|--------------------|---------|-----------|-------------|-------|----------|
| C1 ACME + renewal (20) | 5 | 4 | 3 | 1 | 1 |
| C2 Two-tier / offline root / rotation (20) | 5 | 2 | 4 | 4 | 5 |
| C3 Compose fit, footprint (15) | 4 | 5 | 2 | 4 | 1 |
| C4 License (10) | 5 | 5 | 5 | 5 | 4 |
| C5 Security posture (10) | 3 | 4 | 4 | 3 | 4 |
| C6 Maintenance (10) | 4 | 5 | 5 | 3 | 4 |
| C7 Observability (5) | 3 | 3 | 4 | 2 | 3 |
| C8 CLI path / exit cost (10) | 4 | 2 | 4 | 4 | 3 |
| **Weighted total (/5)** | **4.35** | 3.70 | 3.70 | 3.20 | 3.00 |

Notes on the scores:
- step-ca: only candidate that documents ACME *and* the offline-root plus online-intermediate design and imports an external PKI at init. Docked on C5 for two critical authorization-bypass advisories in 12 months (both in provisioners we can minimise), and on C6 for the ~8.5-month-old last release.
- Caddy: simplest, but the offline-root requirement (FR-6/AC-7) is undocumented, and there is no CLI for one-off certs. Scores for C5 and C6 are partly `unverified` (no advisory lookup done; CVE data not fetched).
- OpenBao: capable, but unseal/policy overhead and unconfirmed ACME details; its score on C1 is a guess at 3 because of that.
- CFSSL / EJBCA: fail C1 (no ACME found / Enterprise-only).

## Rejected / out
- **CFSSL**: no ACME server found; automation of FR-2/FR-3 would need extra tooling.
- **EJBCA CE**: ACME labelled Enterprise; heavy Java stack disproportionate for a homelab.
- **Pebble**: test-only by its own description.

## Recommendation
**step-ca**, confidence **medium-high**. It is the only candidate that satisfies ACME, the two-tier/offline-root model (import externally generated root and intermediate via secrets), a CLI path for one-off certs, small Alpine image and standard Compose bootstrap. It also leaves room for later OIDC-based provisioners (e.g. with the authn spec). Confidence is not "high" because of the critical advisories and unverified fixed versions, and the unverified metrics situation.

Runner-up: **OpenBao PKI** if the lab later wants a general secrets manager anyway; **Caddy** if the offline-root requirement is relaxed. This is not a close call on the spec as written.

## What would change this decision
- The fixed versions of GHSA-h8cp-697h-8c8p / GHSA-q4r8-xm5f-56gw cannot be pinned in a published image tag → reconsider OpenBao.
- Evidence that Caddy can load an externally signed intermediate without its root key, and the owner accepts no CLI path → Caddy becomes viable and simpler.
- The owner wants Prometheus metrics as a must-have rather than desirable, and step-ca cannot expose them.
- Spec relaxes FR-6 (single online CA).

## Risks & exit strategy
- Authorization-bypass class bugs in provisioners: pin a fixed version, enable only the ACME provisioner, keep the CA on an internal network, watch advisories.
- Slow release cadence from the project: monitor; exit if abandoned.
- Metrics gap (NFR-4): rely on logs for v1.
- Exit: root and intermediate are standard PEM files produced outside the CA; leaf certs are short-lived (30d). Migrating means pointing the same root/intermediate at another ACME CA (e.g. OpenBao) and changing the ACME directory URL in clients. Root trust on clients is unaffected.

## Decisions (resolved by @cyferlawyn, 2026-12-08)
1. **step-ca accepted.** Try it first, before other alternatives; OpenBao stays the fallback.
2. **Metrics are desirable only**, not required for v1 (NFR-4 stays optional; rely on logs).
3. Not a question: the plan stage must still verify and pin the fixed step-ca version (see risks).
