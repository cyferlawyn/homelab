# Spec 002: Local DNS for lab service names (*.lab.internal)
Status: Implemented   ·   Issue: #24   ·   Needs research: yes

## Problem / Motivation
Lab service names such as `ca.lab.internal` and `sample.lab.internal` currently resolve only inside Docker networks or via `/etc/hosts` on the lab host. Other devices on the home LAN (laptops, phones, other machines) cannot reach lab services by name without per-device hosts-file edits, so the lab is not usable from a client and the trust-install documentation from spec 001 has nothing to point at. The lab needs one versioned place where service names are defined, resolvable by every LAN client, while remaining LAN-only (no public domain, no internet exposure) and working offline.

## User stories
- As a lab user, I want to open lab services by name from any LAN device, so that I do not edit a hosts file on each device.
- As a lab operator, I want to add a service name by editing a versioned config file, so that names are reviewed in git and no UI clicking is needed.
- As a lab operator, I want the DNS service reachable only from the LAN, so that the lab is never an open resolver.
- As a lab user, I want normal internet names to keep working on devices that use the lab DNS (or via documented per-domain forwarding on the router), so that adopting it does not break everyday browsing.
- As a lab operator, I want the port 53 conflict with host stub resolvers handled in a documented, reproducible way, so that a clean setup works.
- As a service author, I want names to keep resolving between containers in Docker networks, so that existing inter-service traffic (e.g. ACME validation against the CA) does not break.

## Functional requirements
- FR-1: A DNS service runs as a Docker Compose service and is started by the top-level `docker compose up -d` (from a clean clone plus documented bootstrap).
- FR-2: The service is authoritative for the `lab.internal` zone and answers for at least `ca.lab.internal` and `sample.lab.internal` with the lab host's LAN IPv4 address. All lab names point at that single host address. If an IPv6 address for the lab host is configured, the same names also answer `AAAA` with it (best effort; IPv4 takes priority).
- FR-3: Records are defined in version-controlled config files in the repo; adding or changing a name requires only editing that file and reloading or restarting the DNS service only. No client change and no UI or API interaction is required.
- FR-4: The lab host's LAN IPv4 address (and optionally its IPv6 address) used in records is supplied via git-ignored configuration (with a committed `*.example`), not hard-coded in committed records, so that no real addresses are published.
- FR-5: Queries outside `lab.internal` are handled in one of two documented modes; the owner has no preference, so the plan chooses the least-friction default (fewest router/client changes), informed by research: (a) the DNS service forwards them to a configurable upstream resolver, or (b) the service answers only `lab.internal` and the documentation describes per-domain forwarding on the router. The documentation covers what the owner must set on the router/DHCP in the chosen mode; the capability does not configure the router.
- FR-6: The service listens only on the LAN-facing address/interface of the lab host and not on any public interface, and it refuses recursion for clients outside the permitted range (no open resolver). The permitted source range is a configurable value (git-ignored config, committed `*.example`) defaulting to the host's LAN subnet. This is documented.
- FR-7: The service works with no internet access: `lab.internal` names resolve with no external dependency.
- FR-8: The way the service coexists with whatever already listens on port 53 on the lab host (e.g. a host stub resolver) is documented and reproducible from a clean clone.
- FR-9: Name resolution between containers inside Docker networks is unchanged (Docker's embedded resolution keeps working; the lab DNS is not required for it).
- FR-10: Spec 001's ACME validation keeps working once the names resolve through DNS: the CA can validate and issue for `sample.lab.internal` with the DNS service present.
- FR-11: A README section documents operation: how to add a name, reload, point a client or router at the DNS, the port 53 handling, and troubleshooting. Spec 001's trust-install documentation links to it.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): No secrets or real LAN addresses are committed; only `*.example` files for host-specific input.
- NFR-2 (security): The service is not an open resolver and not reachable from outside the LAN; the exposed surface is the minimum needed (DNS on its listening address only).
- NFR-3 (availability): The service has a healthcheck, restart policy, resource-sane limits, a log driver config and a pinned image version, per the constitution.
- NFR-4 (observability): Query/error logs are visible via the container log driver; metrics exposure is desirable if available.
- NFR-5 (reproducibility): The documented bootstrap on a clean clone yields working name resolution with no undocumented manual steps.
- NFR-6 (efficiency): Resource use is suitable for a single home server (small idle footprint).
- NFR-7 (licensing): The chosen tool is open source and self-hosted.

## Acceptance criteria (testable)
- AC-1: After `docker compose up -d` on a clean clone (plus documented bootstrap), the DNS service reports `healthy` (`docker compose ps` / `docker inspect`).
- AC-2: `dig +short ca.lab.internal @<lab-ip>` and `dig +short sample.lab.internal @<lab-ip>` return the configured lab host IPv4 address; if an IPv6 address is configured, `dig +short AAAA` returns it too. CI smoke asserts both from a client container separate from the DNS container; a manual check from a real LAN device other than the lab host is documented.
- AC-3: In the chosen forwarding mode a public name still resolves: for mode (a), `dig +short <public-name> @<lab-ip>` is non-empty (manual check where CI has no internet). For mode (b), the README documents the per-domain forwarding setup, and the lab DNS is verified to answer only for `lab.internal` (documented manual check on the router).
- AC-4: Adding a name works as specified: a test adds a record to the versioned config, reloads or restarts only the DNS service (other services' container IDs/start times unchanged), and the new name resolves (smoke check).
- AC-5: With no outbound internet (DNS container on a network without egress, or equivalent), `lab.internal` names still resolve (smoke check).
- AC-6: The service is bound only to the LAN-facing address: `ss -lntu` (or equivalent) on the host shows port 53 bound to that address and not a wildcard or public interface, where checkable in CI; the binding is documented. A query for a non-lab name from a source outside the permitted LAN range is refused (automated where feasible, otherwise a documented manual check).
- AC-7: The README documents handling of an existing port 53 listener (e.g. host stub resolver), and following it results in the DNS service binding successfully (documented manual check; CI checks the heading exists).
- AC-8: Inter-container resolution still works: from a container on a lab Docker network, another service's Docker name resolves as before (smoke check).
- AC-9: With the DNS service up, the spec 001 smoke test (ACME issuance for `sample.lab.internal`, `curl --cacert <root.crt> https://sample.lab.internal`) still passes.
- AC-10: `docker compose config` and CI lint verify healthcheck, restart policy, log driver config and pinned image version (no `latest`); `gitleaks` passes and `git ls-files` contains the host IP input only as a `*.example` file.
- AC-11: The README contains sections for adding a name, client/router setup, port 53 coexistence and troubleshooting (CI check that headings exist), and spec 001's trust-install docs link to the DNS README.
- AC-12: After `docker compose down && docker compose up -d`, the same records resolve (records live in git-tracked files; smoke check).

## Out of scope
- DNSSEC.
- DHCP, and configuring the owner's router (documentation only).
- Public or split-horizon DNS for real domains; any internet exposure.
- Automatic registration of containers from Docker events (possible follow-up).
- Distributing client trust for the CA (covered by spec 001).
- Dynamic DNS updates and UI-based record management.

## Decisions (owner, PR #25)
- Forwarding mode (FR-5): no owner preference; the plan takes the least-friction option.
- Record targets (FR-2, FR-4): a single lab host address for all names.
- IPv6: AAAA if possible; IPv4 is the priority (FR-2, AC-2).
- Permitted client range (FR-6, AC-6): configurable, defaulting to the host's LAN subnet.

## NEEDS CLARIFICATION
None.
