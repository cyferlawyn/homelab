# Spec 001: Internal CA and certificate issuance for the lab
Status: Draft   ·   Issue: #3   ·   Needs research: yes

## Problem / Motivation
Services in the lab need TLS (constitution rule 4), but per-service self-signed certificates cause browser warnings, inconsistent trust and manual work. The lab needs one certificate authority of its own that issues certificates to other Compose services automatically, works without any public CA or internet access, and is easy for clients to trust. Later capabilities (authentication, reverse proxy, observability) depend on this trust anchor.

## User stories
- As a lab operator, I want a single lab root of trust, so that every service is verified against one CA instead of many self-signed certificates.
- As a service author, I want my Compose service to obtain and renew a certificate automatically, so that I never handle certificates by hand.
- As a lab user, I want to install the root CA certificate on my device with documented steps, so that lab services open without warnings.
- As a lab operator, I want CA key material kept out of git, so that publishing the repo does not compromise the lab.

## Functional requirements
- FR-1: The CA runs as a Docker Compose service and is started by the top-level `docker compose up -d` (from a clean clone plus documented bootstrap).
- FR-2: The CA issues certificates to other Compose services via an automated, standards-based protocol (ACME or equivalent), with no manual per-certificate steps.
- FR-3: Issued certificates are renewed automatically before expiry, without operator action.
- FR-4: The CA operates fully offline; it must not depend on any public CA or external service for issuance or renewal.
- FR-5: The root CA certificate (public part only) can be exported and installed on client devices; steps are documented for the client platforms the lab owner uses.
- FR-6: A sample service is included that obtains a certificate from the CA and serves HTTPS, demonstrating the flow for future services.
- FR-7: Root and intermediate private keys and any CA passwords are never committed; they are generated at bootstrap or provided via Docker secrets / git-ignored files, with only `*.example` files committed.
- FR-8: CA state (keys, issued-cert database) persists across container restarts and `docker compose down`/`up`.
- FR-9: The CA's trust chain and issuance endpoint are reachable by other Compose services over the lab network so later components (reverse proxy, authn, observability) can consume them.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): The root key is not exposed to services other than the CA, and is not used for day-to-day issuance if an intermediate can be used instead (to be settled in research/plan).
- NFR-2 (security): The CA's own endpoints are served over TLS.
- NFR-3 (availability): The CA has a healthcheck, a restart policy and a log driver config, per the constitution.
- NFR-4 (observability): CA issuance and renewal events are visible in logs; metrics exposure is desirable if available.
- NFR-5 (reproducibility): The documented bootstrap on a clean clone yields a working CA with no undocumented manual steps.
- NFR-6 (maintainability): A README section documents operation, bootstrap, trust installation, backup and key rotation expectations.

## Acceptance criteria (testable)
- AC-1: After `docker compose up -d` on a clean clone (plus documented bootstrap), the CA service reports `healthy` (`docker compose ps` / `docker inspect` health status).
- AC-2: The sample service obtains a certificate automatically, and `curl --cacert <exported-root.crt> https://<sample-service>` succeeds with no `-k` (smoke test in CI).
- AC-3: The certificate served by the sample service chains to the lab root (`openssl s_client -verify_return_error -CAfile <root.crt>` exits 0).
- AC-4: Renewal works unattended: with a short certificate lifetime configured for the test, the sample service's certificate serial/notAfter changes without manual action before the original expires (automated check comparing `openssl x509 -serial -enddate` over time).
- AC-5: The CA works with no outbound internet access (the smoke test runs with the CA container on a network without external egress, or equivalent).
- AC-6: The root CA certificate can be retrieved/exported via a documented command or path, and the README documents install steps for client devices; a reviewer can follow them (documented manual check).
- AC-7: `gitleaks` passes and `git ls-files` contains no private key or CA password; only `*.example` files exist for secret inputs.
- AC-8: Data persists: after `docker compose down && docker compose up -d`, the CA has the same root fingerprint and previously issued certificates remain valid.
- AC-9: The CA service has healthcheck, restart policy, log driver config and pinned image version (verified by `docker compose config` + CI lint).

## Out of scope
- Reverse proxy, authentication/authorization, and observability stack deployment (separate specs; this spec only keeps them able to use the CA).
- Public/internet-facing certificates (e.g. from public CAs) and public DNS.
- Hardware security modules and multi-node/HA CA.
- Certificate revocation infrastructure (CRL/OCSP) unless clarified below.
- Distributing the root cert automatically to client devices (MDM etc.); documentation only.

## NEEDS CLARIFICATION
- Which client platforms must the trust-install documentation cover (e.g. Linux, macOS, Windows, iOS, Android, browsers with their own stores)?
- Is a two-tier hierarchy (offline root + online intermediate) required, or is a single online CA acceptable for the lab?
- Desired certificate lifetimes (leaf, intermediate, root) and renewal window?
- How are lab service names resolved (local DNS, `/etc/hosts`, other)? This affects which identifier types the CA must validate; the DNS/naming capability may need its own spec.
- Is revocation (CRL/OCSP) required, or is short-lived certificates sufficient?
- Should non-ACME clients (e.g. services that cannot do ACME) be supported, and how will they obtain certificates?
