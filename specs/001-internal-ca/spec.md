# Spec 001: Internal CA and certificate issuance for the lab
Status: Implemented   ·   Issue: #3   ·   Needs research: yes

## Problem / Motivation
Services in the lab need TLS (constitution rule 4), but per-service self-signed certificates cause browser warnings, inconsistent trust and manual work. The lab needs one certificate authority of its own that issues certificates to other Compose services automatically, works without any public CA or internet access, and is easy for clients to trust. Later capabilities (authentication, reverse proxy, observability) depend on this trust anchor.

## User stories
- As a lab operator, I want a single lab root of trust, so that every service is verified against one CA instead of many self-signed certificates.
- As a service author, I want my Compose service to obtain and renew a certificate automatically, so that I never handle certificates by hand.
- As a lab user, I want to install the root CA certificate on my device with documented steps, so that lab services open without warnings.
- As a lab operator, I want CA key material kept out of git, and the root key kept off the running CA host, so that neither publishing the repo nor compromising the CA host compromises the root of trust.
- As a lab operator, I want to issue a one-off certificate for a device that cannot speak ACME (e.g. an appliance) through a documented manual path.

## Functional requirements
- FR-1: The CA runs as a Docker Compose service and is started by the top-level `docker compose up -d` (from a clean clone plus documented bootstrap).
- FR-2: The CA issues certificates to other Compose services via an automated, standards-based protocol (ACME or equivalent), with no manual per-certificate steps. v1 targets ACME clients.
- FR-3: Issued certificates are renewed automatically, without operator action, once about one third of their lifetime remains.
- FR-4: The CA operates fully offline; it must not depend on any public CA, public domain or other external service for issuance or renewal. It can issue certificates for private DNS names (e.g. under the reserved `.internal` TLD).
- FR-5: The CA uses a two-tier hierarchy: a root CA whose key is generated once and used only to sign the intermediate, and an online intermediate CA that performs all day-to-day issuance.
- FR-6: After bootstrap, the root private key is not present on the running CA host or in any container/volume of the running CA. The documentation describes how the root key is generated, stored offline and backed up.
- FR-7: Certificate lifetimes are configurable, with these defaults: root 10 years, intermediate 5 years, leaf 30 days.
- FR-8: The intermediate can be rotated (replaced by a new intermediate signed by the same root) without changing the root certificate that clients trust; the procedure is documented.
- FR-9: The root CA certificate (public part only) can be exported and installed on client devices. Trust-install steps are documented for each of: Linux, macOS, Windows, iOS, Android, Firefox (own certificate store), and container images / Compose services (how a service gets the root CA into its trust store).
- FR-10: A sample service is included that obtains a certificate from the CA and serves HTTPS, demonstrating the flow for future services.
- FR-11: Root and intermediate private keys and any CA passwords are never committed; they are generated at bootstrap or provided via Docker secrets / git-ignored files, with only `*.example` files committed.
- FR-12: CA state needed to operate (intermediate key, issued-cert database) persists across container restarts and `docker compose down`/`up`.
- FR-13: The CA's trust chain and issuance endpoint are reachable by other Compose services over the lab network so later components (reverse proxy, authn, observability) can consume them.
- FR-14: A documented manual path exists for issuing one-off certificates for non-ACME clients (e.g. an appliance) using the CA's command-line tooling.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): The root key is never exposed to services and is never used for day-to-day issuance; only the intermediate issues leaf certificates.
- NFR-2 (security): The CA's own endpoints are served over TLS.
- NFR-3 (availability): The CA has a healthcheck, a restart policy and a log driver config, per the constitution.
- NFR-4 (observability): CA issuance and renewal events are visible in logs; metrics exposure is desirable if available.
- NFR-5 (reproducibility): The documented bootstrap on a clean clone yields a working CA with no undocumented manual steps.
- NFR-6 (maintainability): A README section documents operation, bootstrap, trust installation per platform, root key backup, and intermediate rotation.
- NFR-7 (security): Revocation is not provided in v1; short leaf lifetimes (FR-7) and intermediate rotation (FR-8) are the compromise-recovery mechanisms.

## Acceptance criteria (testable)
- AC-1: After `docker compose up -d` on a clean clone (plus documented bootstrap), the CA service reports `healthy` (`docker compose ps` / `docker inspect` health status).
- AC-2: The sample service obtains a certificate automatically, and `curl --cacert <exported-root.crt> https://<sample-service>` succeeds with no `-k` (smoke test in CI).
- AC-3: The certificate served by the sample service chains leaf → intermediate → lab root (`openssl s_client -verify_return_error -CAfile <root.crt>` exits 0, and the presented chain contains the intermediate).
- AC-4: With default configuration, the sample service's leaf certificate has a validity of 30 days (`openssl x509 -noout -startdate -enddate`, difference = 30 days). The root and intermediate certificates have validities of 10 years and 5 years respectively (same check), and changing the configured lifetime changes the issued value.
- AC-5: Renewal works unattended: with a short leaf lifetime configured for the test, the sample service's certificate serial/notAfter changes without manual action, when roughly one third of the lifetime remains and before the original expires (automated check comparing `openssl x509 -serial -enddate` over time).
- AC-6: The CA works with no outbound internet access (the smoke test runs with the CA container on a network without external egress, or equivalent) and issues for a `.internal` DNS name that is not resolvable via public DNS.
- AC-7: After bootstrap, the root private key is absent from the CA host: no root key file exists in the repo working tree, in any Docker volume or secret mounted by the running stack, or inside any running container (`git ls-files` and a scripted `find`/`docker exec` check for the root key file/fingerprint return nothing), while the intermediate certificate still verifies against the root certificate.
- AC-8: The root CA certificate can be retrieved/exported via a documented command or path, and the README contains a trust-install section for each of Linux, macOS, Windows, iOS, Android, Firefox, and container images/Compose services (CI check that each heading exists; a reviewer follows at least one platform as a documented manual check).
- AC-9: `gitleaks` passes and `git ls-files` contains no private key or CA password; only `*.example` files exist for secret inputs.
- AC-10: Data persists: after `docker compose down && docker compose up -d`, the CA has the same root fingerprint and previously issued certificates remain valid.
- AC-11: The CA service has healthcheck, restart policy, log driver config and pinned image version (verified by `docker compose config` + CI lint).
- AC-12: The README documents intermediate rotation, and a test rotates the intermediate: after rotation a newly issued leaf validates against the unchanged root certificate (smoke test or documented manual check).
- AC-13: The README documents the manual one-off certificate path using the CA's CLI, and following it yields a certificate that validates against the lab root (documented manual check).

## Out of scope
- Reverse proxy, authentication/authorization, and observability stack deployment (separate specs; this spec only keeps them able to use the CA).
- Public/internet-facing certificates (e.g. from public CAs) and public DNS.
- Hardware security modules and multi-node/HA CA.
- Local DNS / name resolution for lab services: postponed. For now names are assumed to resolve via `/etc/hosts` or Docker network aliases, in a private zone such as `.internal`. A local DNS capability is a follow-up with its own issue/spec.
- Certificate revocation infrastructure (CRL/OCSP): postponed; not required in v1 (see NFR-7).
- Automated certificate issuance for non-ACME clients: postponed; v1 offers only the documented manual path (FR-14).
- Distributing the root cert automatically to client devices (MDM etc.); documentation only.

## NEEDS CLARIFICATION
None. The previously open items were resolved with proposed homelab defaults in issue #3; the owner confirms or amends them by reviewing and merging this PR.
