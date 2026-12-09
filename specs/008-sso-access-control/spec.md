# Spec 008: SSO and access control for lab services
Status: Draft   ·   Issue: #44   ·   Needs research: yes

## Problem / Motivation
Lab web services each have their own login, or none at all. Users must sign in repeatedly, and services without authentication are open to anyone on the LAN. The lab will gain a reverse proxy / TLS ingress (issue #39, spec 003) and an OIDC identity provider (issue #43). This capability connects them: a user signs in once, and a service is reachable only by the groups allowed to use it, including services with no authentication of their own. The policy (which group may reach which service) is declared in git.

## User stories
- As a lab user, I want to sign in once and reach every service I am allowed to use, so that I do not log in separately per service.
- As a lab operator, I want to declare which group may reach which service in versioned config, so that access is reviewed in git.
- As a lab operator, I want services without their own authentication protected at the proxy, so that they are not open to the whole LAN.
- As a lab operator, I want services with native OIDC support to use the identity provider directly, so that they receive the user's identity and groups.
- As a lab operator, I want access denied when the identity provider is down, so that an outage never opens a service.
- As a lab user outside a service's allowed group, I want a clear "forbidden" response, so that I know I am signed in but not permitted.

## Functional requirements
- FR-1: Protected lab web services are reachable only through the ingress (spec 003) and only after successful authentication against the lab identity provider (issue #43). Protected services publish no host ports that bypass the ingress.
- FR-2: One sign-in session covers all protected services: after one login, a second protected service in the lab zone is reachable without another login prompt (within the session lifetime).
- FR-3: An unauthenticated request to a protected service is redirected to the identity provider's login and never reaches the service.
- FR-4: The access policy maps each protected service to the group(s) allowed to reach it. It is declared per service in version-controlled config. Changing a service's policy requires only editing that config and reloading the affected components.
- FR-5: An authenticated user who is not in an allowed group receives HTTP 403 and never reaches the service.
- FR-6: Two enforcement modes are supported, selectable per service: (a) for services without native OIDC support, the ingress delegates the allow/deny decision to a component that consults the identity provider (forward-auth or equivalent); (b) for services with native OIDC support, the service is registered as an OIDC client of the identity provider.
- FR-7: Fail closed: if the identity provider or the authorization component is unreachable or errors, requests to protected services are denied (error status or refused connection) and never served. A declared protected service with no policy entry is denied to everyone. Being unprotected is an explicit, reviewable opt-out.
- FR-8: Group membership comes from the identity provider. Seed users and groups for testing (at least one user in an allowed group and one outside it) are defined in committed non-secret config; their credentials come from git-ignored configuration with committed `*.example` placeholders.
- FR-9: At least two different lab services are protected: the spec 003 sample service (proxy-enforced) and one more. The native-OIDC path is demonstrated with a real service if a suitable one exists, otherwise with a stub OIDC client, and the client-registration procedure is documented.
- FR-10: On the proxy-enforced path, the authenticated user identity and groups are passed to the backend where it can use them, and clients cannot spoof those identity values.
- FR-11: Ending the session at the identity provider (logout) ends access to protected services within a documented, bounded delay.
- FR-12: A README section documents how to protect a new service, declare its group policy, register an OIDC client, the seed users, and troubleshooting.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): No secrets (client secrets, session keys, user passwords) are committed; only `*.example` placeholders. Secrets come via Docker secrets or git-ignored `.env`.
- NFR-2 (security): All endpoints involved use TLS with certificates from the lab CA (spec 001). No component uses `-k` or skips verification.
- NFR-3 (security): Session cookies are `Secure` and `HttpOnly` and scoped to the lab zone `lab.internal`.
- NFR-4 (availability): Every new service has a healthcheck, restart policy, resource-sane limits, a log driver config and a pinned image version, per the constitution.
- NFR-5 (observability): Allow and deny decisions (user, service, outcome) are logged via the container log driver; metrics are desirable if available.
- NFR-6 (reproducibility): A clean clone plus documented bootstrap yields working SSO and policy with no undocumented manual steps, and works offline once images are pulled.
- NFR-7 (efficiency): Resource use suits a single home server.
- NFR-8 (licensing): All components are open source and self-hosted; no SaaS accounts.

## Acceptance criteria (testable)
- AC-1: `curl -sI https://<protected>.lab.internal` with no session returns a redirect whose `Location` is the identity provider's login URL, and the backend receives no request (backend access log or counter unchanged). CI smoke runs it from a client container separate from the ingress, with `--cacert <lab root>` and no `-k`.
- AC-2: With the two seeded users, the user in the allowed group completes login and gets HTTP 200 with the service's content; the user outside the group gets HTTP 403 for the same service. Scripted in smoke; a manual browser check is documented.
- AC-3: After one login, a request with the same session (cookie jar) to a second protected service returns 200 with no new login redirect (smoke).
- AC-4: With the identity provider container stopped, requests to a protected service both with a previously valid session and with no session are denied (non-2xx, no service content). Smoke stops and restarts the provider, and access recovers after restart.
- AC-5: If the authorization component is separate from the identity provider, stopping it also results in denial (same check as AC-4).
- AC-6: Policy is read from committed config: a test changes a service's allowed group, reloads, and a user's outcome flips between 200 and 403 without restarting unrelated services (container start times unchanged).
- AC-7: A protected-service declaration lacking a policy entry is denied to every user (smoke) and is flagged by a CI lint check over the config.
- AC-8: Spoofing: a request carrying forged identity headers and no valid session is still redirected or denied, and a stub backend that echoes headers never sees the forged values (smoke).
- AC-9: A native OIDC client completes the authorization-code flow against the identity provider and receives the user's group claim (scripted check).
- AC-10: After logout at the identity provider, a request with the old session is denied within the documented delay (smoke).
- AC-11: `docker compose config` shows no host-published web ports on protected backends (CI check), so the ingress cannot be bypassed from the LAN.
- AC-12: `Set-Cookie` headers from the login flow include `Secure`, `HttpOnly` and the domain scope from NFR-3 (smoke).
- AC-13: Allow and deny decisions for smoke-test requests appear in `docker compose logs` with user, service and outcome (smoke).
- AC-14: `docker compose config` and CI lint verify healthcheck, restart policy, log driver config and pinned image version (no `latest`) for every new service. `gitleaks` passes, and `git ls-files` contains secret-bearing input only as `*.example`.
- AC-15: The README has sections for protecting a new service, declaring policy, registering an OIDC client, seed users and troubleshooting (CI check that headings exist).
- AC-16: After `docker compose down && docker compose up -d`, AC-1 to AC-3 pass again (smoke).

## Out of scope
- Fine-grained per-resource authorization inside applications.
- Device posture checks.
- Replacing service-local accounts that cannot be disabled.
- Internet exposure, public domains, cloud or SaaS identity providers.
- Choosing or deploying the reverse proxy (issue #39, spec 003) and the identity provider (issue #43); this spec only wires them together.
- Multi-factor policy and user self-service flows (owned by the identity provider capability).

## NEEDS CLARIFICATION
- Dependencies #39 (spec PR #50) and #43 (no spec yet) are not merged. Research and plan need both specs Approved, since the enforcement mechanism depends on the chosen proxy and identity provider. Is that sequencing accepted?
- Which services are protected first? Only the spec 003 sample service exists today. Is the sample plus a stub OIDC client enough, or should real services (e.g. the observability UI from PR #51) be included?
- What session lifetime and maximum delay after logout or group removal is acceptable (FR-11, AC-10)?
- Should the policy also support an explicit "any authenticated user" rule besides named groups?
- Spec numbering: resolved by the maintainer. Earlier spec agents all started from the last spec on main, so numbers collided (003, 004). This spec is renumbered to 008.
