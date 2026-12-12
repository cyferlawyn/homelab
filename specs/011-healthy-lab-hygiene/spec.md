# Spec 011: A healthy lab stays quiet and clean (false alerts and leftover one-shot container)
Status: Implemented   ·   Issue: #123, #124   ·   Needs research: no

## Problem / Motivation
A freshly started, healthy lab does not look healthy:

- Two alert rules from spec 004 fire permanently (#123). The certificate-expiry alerts fire for the CA's own server certificate, which the CA issues and renews itself with a 24 hour lifetime and which is therefore always below the warning and critical thresholds. The container-down alert fires for any Compose service that ran in the last day and has no running container, so it fires for one-shot services that exit successfully by design.
- After `docker compose up -d --wait` a stopped one-shot container of spec 001 stays behind (`Exited (0)`) (#124). It appears next to the healthy stack in `docker ps -a` and Docker Desktop, is reported by container metrics as a service without a running container, and looks like a failure to anyone who does not know it is a one-shot. It exists only so the CA's database directory is writable by the unprivileged CA process from the first start.

Alerts that always fire teach the operator to ignore them and bury real ones; a leftover exited container does the same for the container list. Both must go without weakening real detection or the CA's hardening. The two issues are one story: the leftover one-shot is what triggers the container-down false alert, and both are fixed and verified together on a freshly started stack.

## User stories
- As a lab operator, I want no alert to fire on a healthy, freshly started lab, so that every alert I receive means something.
- As a lab operator, I want an unreachable CA, a lab certificate nearing expiry, and a stopped or crash-looping long-running service to still alert, so that quieting false alerts does not hide real failures.
- As a lab operator, I want the container list after startup to contain only running, healthy services, so that I do not mistake a one-shot for a failure.
- As a lab operator with an existing lab, I want the change to start on my populated CA database without wiping anything, so that issued state and certificate persistence are kept.
- As a service author, I want a future one-shot service not to raise a container-down alert, without editing the alert rule, so that adding one needs no central change.

## Functional requirements
- FR-1: Certificate-expiry alerts do not fire for the CA's own server certificate (the endpoint whose certificate the CA itself renews on a short lifetime). The CA endpoint remains probed for reachability, and an unreachable or unhealthy CA still alerts.
- FR-2: Certificate-expiry alerts still fire, at the configured warning and critical thresholds, for every other probed lab certificate (lab leaf certificates, ingress and monitoring endpoints). Which endpoints are exempt is stated in configuration kept with the monitoring definition, not inferred by a hard-coded name inside the rule expression; the exemption is documented with its reason.
- FR-3: The container-down alert does not fire for a Compose service that is a one-shot, meaning a service that is by design expected to run once and exit. A service is identified as a one-shot by something declared in its Compose definition (for example its restart policy or a label), not by a list of service names kept in the alert rule, so adding a one-shot needs no rule change. The convention is documented.
- FR-4: The container-down alert still fires for a long-running service that has stopped or is crash-looping, and for one that was never started although defined.
- FR-5: After `docker compose up -d --wait` from a clean clone plus the documented bootstrap, no container of the project is left in a stopped state. The CA's database directory is writable by the CA process from its first start without a container that remains afterwards.
- FR-6: The CA keeps its current hardening: it runs unprivileged, with a read-only root filesystem and all capabilities dropped. No privileged container, no mount of the Docker socket and no host path outside the workspace is introduced.
- FR-7: Starting the new version on a lab with an already populated CA database volume works without errors and without deleting or recreating that volume. Certificates and CA state issued before the upgrade remain valid and usable.
- FR-8: Existing thresholds (certificate warning and critical days, container-down delay) stay configurable through `.env` exactly as before; no new mandatory setting is added.
- FR-9: Both rule changes are covered by rule unit tests (synthetic data) with negative and positive cases, and the existing scripted alert tests keep passing.
- FR-10: The READMEs and docs of the affected services (monitoring, CA) describe the new behavior: which endpoints are exempt from expiry alerts and why, how a one-shot is declared, and how the CA's database directory gets its ownership.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): No loss of hardening: nothing in the CA container gains privileges, capabilities or writable filesystems it does not have today. Any new base image is pinned by tag and digest (constitution).
- NFR-2 (security): No TLS verification is skipped, and no secret or real LAN address is committed.
- NFR-3 (reproducibility): A fresh clone plus the documented bootstrap and `docker compose up -d --wait` still brings the whole lab up, and `docker compose down && docker compose up -d --wait` restarts it with state intact.
- NFR-4 (observability): The change reduces alerting noise only. No alert for a real failure is removed or delayed, and the monitoring of the CA's reachability and metrics is unchanged.
- NFR-5 (CI): `scripts/ci/bootstrap.sh` and `scripts/ci/smoke.sh` stay green; the smoke check covers the "no stopped container after startup" outcome.

## Acceptance criteria (testable)
- AC-1: Rule unit test (`promtool test rules`): a probe of the CA's own server certificate with about 24 hours of remaining validity produces neither `CertificateExpiringSoon` nor `CertificateExpiryCritical`.
- AC-2: Rule unit test: a probe of a non-exempt lab endpoint with remaining validity below the warning threshold fires `CertificateExpiringSoon`, and below the critical threshold also `CertificateExpiryCritical`.
- AC-3: Rule unit test: the CA probe failing (`probe_success == 0`) still fires `ProbeFailed` after the configured down time.
- AC-4: Rule unit test: an exited one-shot service (declared as such as per FR-3) produces no `ContainerDown`; a stopped long-running service does; a long-running service that disappears and returns (crash loop) does while it has no running container.
- AC-5: The exemption mechanism for FR-1 and the one-shot declaration for FR-3 are checked by a CI check or unit test that fails if the rule expression contains a hard-coded service or endpoint name (grep or test on the rendered rules).
- AC-6: From a clean clone after the documented bootstrap and `docker compose up -d --wait`, `docker ps -a --filter status=exited` (scoped to the Compose project) lists no container, and this is asserted in `scripts/ci/smoke.sh`.
- AC-7: On the same healthy stack, once the configured `for` times (including `MON_DOWN_FOR`) have passed, the Prometheus alerts API lists only `Watchdog` as firing, checked by a script against the lab root (no `-k`).
- AC-8: `docker compose down && docker compose up -d --wait` followed by `scripts/pki-smoke.sh` passes, including its certificate persistence check.
- AC-9: Upgrade check: with a CA database volume populated by the previous version, the new version starts healthy, `docker volume inspect` still shows the same volume (same creation time), and a certificate issued before the upgrade still verifies.
- AC-10: Hardening check: `docker inspect` (or `docker compose config`) of the CA service shows non-root user, read-only root filesystem and `cap_drop: ALL`; no service is privileged or mounts the Docker socket other than documented exceptions.
- AC-11: `scripts/monitoring-test-alerts.sh` (scripted AC-4 and AC-5 of spec 004) still passes.
- AC-12: `yamllint`, `shellcheck`, `docker compose config -q`, the monitoring config and rule validators and `gitleaks` pass; every new base image is pinned by digest.
- AC-13: The README sections named in FR-10 exist and a CI check confirms their headings.

## Out of scope
- Other one-shot or short-lived certificates beyond the CA's own server certificate; none is known today.
- Changing certificate lifetimes, the CA's renewal behavior or the alert thresholds themselves.
- Dashboards for these states (spec 006) and notification channel changes.
- The Windows quick start, PKI check scripts that can pass silently, and image-pin tracking (separate issues).
- Wiping or migrating an existing CA database by hand; the upgrade must work without it.

## NEEDS CLARIFICATION
None. (The number 011 skips 007 to 010, which the planned capability issues #43 to #46 reserve.)
