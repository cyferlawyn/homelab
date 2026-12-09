# Spec 005: Identity provider (OIDC) for lab users and services
Status: Draft   ·   Issue: #43   ·   Needs research: yes

## Problem / Motivation
Lab services each keep their own local accounts, so there is no single place to define who a user is, which groups they belong to, or to enforce multi-factor authentication. The lab needs one identity provider that holds users and groups and speaks standard OIDC, so services can authenticate people instead of managing accounts. Administrators must be protected by a second factor, and the operator must still have a documented way back in if that protection locks them out. The setup must be reproducible from git, with secrets kept outside it.

## User stories
- As a lab operator, I want one directory of users and groups, so that I manage identities in a single place.
- As a service owner, I want to authenticate users via standard OIDC and receive group claims, so that I can authorise by group without local accounts.
- As an administrator, I want admin login to require a second factor, so that a stolen password alone is not enough.
- As a lab operator, I want a documented break-glass path, so that an admin lockout does not require rebuilding the lab.
- As a lab operator, I want to destroy and recreate the stack and get the same users and groups back, so that the lab stays reproducible.

## Functional requirements
- FR-1 The identity provider issues OIDC tokens via the authorization-code flow and publishes a standard OIDC discovery document.
- FR-2 Users and groups are defined in version-controlled configuration or provisioned from files in git, not created by hand in a UI only.
- FR-3 Tokens carry the user's group memberships as a claim.
- FR-4 Relying-party clients (at least one test client) are registered from configuration.
- FR-5 Administrator accounts must complete a second factor (TOTP or WebAuthn) to log in.
- FR-6 A break-glass procedure restores admin access after a lockout (lost second factor or forgotten password); it is documented and uses a secret stored outside git.
- FR-7 The identity provider is reachable at an `<idp>.lab.internal` name through the lab reverse proxy (#39), with the name resolved by lab DNS (#24).
- FR-8 Optional: SAML or LDAP is offered only if a lab service requires it; not needed for acceptance.
- FR-9 State that must survive recreation beyond what config provides is kept in named, documented persistent storage, with a documented backup/restore step.

## Non-functional requirements (security, availability, observability)
- NFR-1 All endpoints use TLS with certificates issued by the lab CA via ACME (#3); no check anywhere skips certificate verification.
- NFR-2 No secrets in git; secrets come from Docker secrets or a git-ignored `.env`, with `*.example` placeholders committed.
- NFR-3 Open source, self-hosted, no cloud services or SaaS accounts; works offline once images are pulled.
- NFR-4 LAN-only: not exposed to the internet.
- NFR-5 Modest resource use suitable for a single homelab host; resource limits are set.
- NFR-6 Project service rules apply: pinned image versions and digests, healthcheck, restart policy, log driver config, README section.
- NFR-7 Observability: health and logs follow the lab's logging/metrics conventions; authentication failures are logged.
- NFR-8 Email delivery is used only if the chosen tool strictly requires it.

## Acceptance criteria (testable)
- AC-1 The OIDC discovery document is fetched over HTTPS at `https://<idp>.lab.internal/...` through the proxy, validating against the lab CA with no `-k`; a smoke script asserts HTTP 200 and the presence of `issuer`, `authorization_endpoint`, `token_endpoint` and `jwks_uri`.
- AC-2 A test client completes an authorization-code login with a seeded test user and receives a token whose decoded claims include the user's seeded groups; checked by a scripted client flow in CI.
- AC-3 Admin login requires a second factor; checked by a scripted or documented manual test showing a password-only admin login yields no session or token.
- AC-4 After `docker compose down -v` and bring-up with the documented bootstrap, seeded users and groups exist again and AC-2 passes; checked by a destroy/recreate cycle in CI.
- AC-5 A secret scan over the repo finds no real secrets, and every secret the service uses has a committed `*.example` placeholder; checked in CI.
- AC-6 Following the README break-glass procedure on a stack whose admin second factor is unavailable restores admin login; checked by a documented manual test (automated where feasible). The break-glass secret is not in git.
- AC-7 The service definition has a pinned image (tag and digest), healthcheck, restart policy and log driver config, and the container reports healthy; checked by compose lint and smoke checks.
- AC-8 After images are pulled, AC-1 and AC-2 pass with no outbound internet access; checked by a documented manual test.

## Out of scope
- SSO enforcement in front of services (separate issue).
- External identity federation.
- Self-service sign-up.
- Email delivery beyond what the tool strictly needs.
- Migrating existing services onto the identity provider.

## NEEDS CLARIFICATION
- Spec numbering: open PRs #50 and #51 both use 003. This spec uses 005 to avoid a clash; renumber on merge if preferred.
- Dependency state: #39 (proxy) is only a spec in flight (PR #50) and #24 (DNS) has spec and research but no implementation yet. Should AC-1/AC-2 be verified in CI against those components, or against a stand-in until they land? (Affects planning order, not scope.)
- Second factor: TOTP only, WebAuthn only, or either? Admins only, as the issue says, or all users?
- Break-glass secret: what form is acceptable (recovery admin credential, one-time recovery token), and where does the operator keep it outside git?
- Is SAML or LDAP needed by any planned service now, or deferred entirely (FR-8)?
- Hostname: confirm the `<idp>` label (e.g. `auth`) or leave it to the plan.
- Real admin users: defined in git with credentials supplied via secrets, or created during bootstrap? Seeded test users are fixtures only.
