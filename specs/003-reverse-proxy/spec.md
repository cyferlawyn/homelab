# Spec 003: Reverse proxy and TLS ingress for lab services
Status: Draft (clarifications resolved, ready for review)   ·   Issue: #39   ·   Needs research: yes

## Problem / Motivation
Each lab web service would otherwise handle its own certificates and publish its own host port, so users must remember ports and every service repeats the ACME client setup from spec 001. The lab needs a single TLS entry point: every web service is reachable as `<name>.lab.internal` over HTTPS on the standard port, with a certificate from the lab CA (spec 001), using names resolved by the lab DNS (spec 002). It is the base for dashboards, the identity provider and SSO, and it must be able to delegate authentication to an external provider in a later capability. Access stays LAN-only and works offline.

## User stories
- As a lab user, I want to open any lab web service at `https://<name>.lab.internal` from any LAN device, so that I need no ports or per-service certificate handling.
- As a lab operator, I want the entry point to obtain and renew its certificates from the lab CA automatically, so that no manual certificate work is needed.
- As a service author, I want to declare a service's route in config next to that service, so that adding a service does not mean hand-editing a central file.
- As a lab operator, I want adding or changing a route to need only a reload of the entry point, so that other routes see no downtime.
- As a lab user, I want plain HTTP requests redirected to HTTPS, so that I never end up on an unencrypted page.
- As a future SSO implementer, I want the entry point to be able to delegate authentication to an external provider, so that auth can be added per route later without replacing the ingress.
- As a lab operator, I want the ingress reachable only from the LAN, so that nothing is exposed to the internet.

## Functional requirements
- FR-1: An ingress service runs as a Docker Compose service, started by the top-level `docker compose up -d` (from a clean clone plus documented bootstrap).
- FR-2: The ingress listens on the standard HTTP and HTTPS ports of the lab host's LAN address only, not on a wildcard or public interface.
- FR-3: For each declared route, it serves `<name>.lab.internal` over TLS and proxies requests to the backing service on a lab Docker network. Backend services publish no host ports for web traffic.
- FR-4: Certificates for served names are obtained from the lab CA via ACME (spec 001) and renewed automatically without operator action. The ingress trusts the lab root, and no component uses `-k` or skips verification.
- FR-5: Plain HTTP requests are redirected to the equivalent HTTPS URL.
- FR-6: Routes are declared per service, in version-controlled config (labels or files placed with the service), not in one central file that must be edited for every new service.
- FR-7: Adding, changing or removing a route requires only a reload of the ingress (or no action), with no restart of other services and no downtime for other routes.
- FR-8: Names resolve through the lab DNS (spec 002, implemented). A new routed service needs a DNS record only if its name is not already covered; spec 002 records may be extended as part of this capability.
- FR-9: A separate sample backend service (not the spec 001 sample) demonstrates the flow for future services.
- FR-10: The design allows delegating authentication to an external provider per route (forward-auth or equivalent) in a follow-up. This capability does not enforce authentication and must not block that follow-up.
- FR-11: Requests for unknown host names get a defined response (an error status or a refused connection) and never another service's content.
- FR-12: A README section documents how to add a route, how to reload, bootstrap/trust steps and troubleshooting.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): No secrets or real LAN addresses are committed. Host-specific input comes from git-ignored config or `.env` with committed `*.example` files.
- NFR-2 (security): TLS is used on every endpoint, including ingress-to-backend traffic where the backend supports it. Any plaintext hop is on an isolated Docker network and documented.
- NFR-3 (security): The ingress exposes only HTTP/HTTPS on the LAN address. Any admin or metrics endpoint is not reachable from the LAN unless documented and protected.
- NFR-4 (availability): The service has a healthcheck, restart policy, resource-sane limits, a log driver config and a pinned image version (no `latest`).
- NFR-5 (observability): Access and error logs are visible via the container log driver. Metrics exposure is desirable if available.
- NFR-6 (offline): Once images are pulled, the ingress works with no internet access.
- NFR-7 (reproducibility): The documented bootstrap on a clean clone yields a working ingress with no undocumented manual steps.
- NFR-8 (efficiency): Small idle footprint suitable for a single home server.
- NFR-9 (licensing): The chosen tool is open source and self-hosted, with no SaaS accounts.

## Acceptance criteria (testable)
- AC-1: After `docker compose up -d` on a clean clone (plus documented bootstrap), the ingress reports `healthy` (`docker compose ps` / `docker inspect`).
- AC-2: `curl --cacert <lab root> https://sample.lab.internal` returns HTTP 200 with no `-k`. CI smoke runs it from a client container separate from the ingress; a manual check from a second LAN device is documented.
- AC-3: The certificate served for `sample.lab.internal` was issued by the lab CA, chains to the lab root and is currently valid (`openssl s_client -verify_return_error -CAfile <root.crt>` exits 0; `openssl x509 -noout -issuer -startdate -enddate` checked). CI smoke asserts this.
- AC-4: Renewal is automatic: with a short leaf lifetime configured for the test, the served certificate's serial/notAfter changes with no manual action before the original expires (automated check comparing `openssl x509 -serial -enddate` over time, reusing the spec 001 nightly pattern where applicable).
- AC-5: `curl -sI http://sample.lab.internal` returns a redirect status (301/302/307/308) whose `Location` is the `https://` URL (CI smoke).
- AC-6: Adding a routed service is a config change plus an ingress reload only. A test adds a new route, reloads the ingress, and the new name returns 200 while other containers' IDs/start times are unchanged. A request loop against an existing route during the reload sees no failed requests (smoke check).
- AC-7: A route declaration lives next to the service it routes to. The change adding the sample route edits no central ingress file beyond what the chosen mechanism requires (reviewed in the plan; CI checks that the test route is added without modifying the ingress's own config file).
- AC-8: A request with an unknown `Host` (e.g. `https://unknown.lab.internal`) never returns another service's content: it gets a documented error status or a refused connection (smoke check).
- AC-9: Host ports 80 and 443 are bound only to the LAN address: `ss -lnt` (or equivalent) on the host shows no wildcard or public binding, where checkable in CI. Backend services publish no host web ports (`docker compose config` check).
- AC-10: With no outbound internet (ingress on a network without egress, or equivalent), the sample route still serves and the ingress still obtains/renews from the CA (smoke check).
- AC-11: A route can be configured to require forward authentication, shown by a documented example or a stubbed test where a dummy auth endpoint causes 401/403, without enforcing auth on default routes. The follow-up SSO spec owns real enforcement.
- AC-12: Ingress logs for a request to the sample route appear via `docker compose logs` (smoke check).
- AC-13: `docker compose config` and CI lint verify healthcheck, restart policy, log driver config and pinned image version (no `latest`). `gitleaks` passes, and `git ls-files` contains host-specific input only as `*.example`.
- AC-14: The README has sections for adding a route, reload, bootstrap/trust and troubleshooting (CI check that headings exist).
- AC-15: After `docker compose down && docker compose up -d`, the sample route works again with a valid certificate (smoke check).

## Out of scope
- Authentication enforcement and the identity provider (separate SSO capability).
- WAF rules, rate limiting and bot protection.
- Load balancing across multiple hosts.
- TCP/UDP stream proxying beyond what the chosen tool offers by default.
- Internet exposure, public certificates and public DNS.
- Distributing client trust for the lab root (spec 001) and DNS setup (spec 002).

## Resolved clarifications
Answered by the issue author on issue #39:
- Smoke checks depend on spec 002 (DNS), which is now implemented; no test-only name mapping is needed.
- Plaintext between ingress and backend is acceptable on an isolated Docker network for backends without TLS. It is documented per route (NFR-2).
- The sample routed service (FR-9) is a separate sample backend; the spec 001 sample service is not moved behind the ingress.
- Wildcard certificates (`*.lab.internal`) are acceptable as well as per-name certificates; research picks the better fit for the chosen tool and the CA's ACME capabilities.

## NEEDS CLARIFICATION
None.
