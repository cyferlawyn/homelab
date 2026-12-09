# Tasks 001: Internal CA and certificate issuance
Spec: ./spec.md · Plan: ./plan.md · Issue: #3
Legend: [ ] todo · [x] done · [P] parallelizable (no dependency on sibling [P] tasks)

- [x] T1 Validate plan assumptions (spike, no merged infra)
  - Files: `specs/001-internal-ca/research-notes.md` (short findings; only if deviations) – otherwise PR comment
  - Covers: AC-2, AC-5, AC-6 (de-risks)
  - Depends on: none
  - Done when: a throwaway run shows step-ca 0.30.2 accepts `ca.json` options `claims.defaultTLSCertDuration`, `minTLSCertDuration`, and ACME http-01 works over Docker aliases on an `internal: true` network; advisories for step-ca re-checked. Deviations are listed and, if any, sent back as a separate spec/plan PR.

- [x] T2 Repo scaffolding: ignores, env and secret examples
  - Files: `.gitignore` (add `pki/`, `pki-offline/`), `.env.example` (lifetimes, hostnames, `PKI_OFFLINE_DIR`), `pki/secrets/*.example`
  - Covers: AC-9
  - Depends on: none
  - Done when: `git check-ignore pki/certs/root_ca.crt pki-offline/x` matches; `git ls-files | grep -Ei '\.key$|password'` lists only `*.example`; `yamllint .` clean.

- [x] T3 Bootstrap script: root, intermediate, ca.json
  - Files: `scripts/pki-bootstrap.sh`, `infra/step-ca/ca.json.tmpl`
  - Covers: AC-4, AC-7, AC-9
  - Depends on: T1, T2
  - Done when: on a clean clone `scripts/pki-bootstrap.sh` creates `pki/certs/{root_ca,intermediate_ca}.crt`, the encrypted intermediate key and password secret, writes the root key only to `PKI_OFFLINE_DIR`, refuses a dir inside the working tree, and `openssl verify -CAfile pki/certs/root_ca.crt pki/certs/intermediate_ca.crt` passes; validity is 10y/5y by default; `shellcheck` clean.

- [x] T4 step-ca Compose service
  - Files: `infra/step-ca/compose.yaml`, `infra/step-ca/README.md` (service, bootstrap, root-key backup sections), `compose.yaml` (top-level `include:`)
  - Covers: AC-1, AC-6, AC-10, AC-11
  - Depends on: T3
  - Done when: `docker compose up -d --wait` reports `step-ca` healthy; pinned tag+digest, restart, logging, healthcheck, resource limits, hardening and `lab-pki` (`internal: true`) present in `docker compose config`; `down && up -d --wait` keeps the same root fingerprint.

- [x] T5 Sample ACME client service
  - Files: `infra/pki-sample/{compose.yaml,Caddyfile,README.md}`, `compose.yaml` (include), `lab-edge` network
  - Covers: AC-2, AC-3, AC-11
  - Depends on: T4
  - Done when: `curl --cacert pki/certs/root_ca.crt --resolve sample.lab.internal:8443:127.0.0.1 https://sample.lab.internal:8443` succeeds without `-k`; `openssl s_client -verify_return_error -showcerts` exits 0 with ≥2 certs presented.

- [x] T6 Smoke test script and CI wiring
  - Files: `scripts/pki-smoke.sh`, `scripts/pki-check-config.sh` (healthcheck/restart/logging/`@sha256` assertions), `scripts/ci/smoke.sh` (calls both scripts; the `smoke` job runs it automatically when present – agents cannot edit `.github/workflows/`)
  - Covers: AC-1, AC-2, AC-3, AC-4, AC-6, AC-9, AC-10, AC-11
  - Depends on: T5
  - Done when: `scripts/pki-smoke.sh` passes locally and in the CI `smoke` job (via `scripts/ci/smoke.sh`), asserting leaf 30d / intermediate 5y / root 10y, the `Internal=true` network, failed egress from `step-ca`, persistence across `down/up`, and no non-example key/password files; `shellcheck` clean.

- [x] T7 Root key absence check [P]
  - Files: `scripts/pki-check-root-key-absent.sh`, call from `scripts/pki-smoke.sh`
  - Covers: AC-7
  - Depends on: T6
  - Done when: after bootstrap the script finds the root key fingerprint nowhere in the working tree, `git ls-files`, Docker volumes or running containers, and exits non-zero in a negative test where a root key is placed in the repo.

- [ ] T8 Unattended renewal test (separate/nightly CI job) [P]
  - Files: `scripts/pki-test-renewal.sh`, `scripts/ci/nightly.sh` (calls the renewal test; run by the human-owned `.github/workflows/nightly.yml`, which agents cannot edit), test-only config override
  - Covers: AC-4 (configurable lifetime), AC-5
  - Depends on: T6
  - Done when: with `LEAF_LIFETIME=6m` the leaf serial and notAfter change before the first notAfter with no manual action; the `Nightly` workflow passes when dispatched (Actions → Nightly → Run workflow), via `scripts/ci/nightly.sh`.

- [ ] T9 Intermediate rotation
  - Files: `scripts/pki-rotate-intermediate.sh`, `infra/step-ca/README.md` (rotation section), smoke step
  - Covers: AC-12
  - Depends on: T6
  - Done when: after the script runs, the root cert fingerprint is unchanged, a newly issued leaf validates against the old `root_ca.crt`, and the rotation procedure is in the README.

- [ ] T10 Manual one-off certificate path [P]
  - Files: `scripts/pki-issue-manual.sh`, `infra/step-ca/README.md` (manual issuance section)
  - Covers: AC-13
  - Depends on: T3
  - Done when: `scripts/pki-issue-manual.sh appliance.lab.internal` yields a cert/key and `openssl verify -CAfile pki/certs/root_ca.crt` succeeds; documented.

- [ ] T11 Trust-install documentation and docs check
  - Files: `infra/step-ca/README.md` (root export + sections: Linux, macOS, Windows, iOS, Android, Firefox, Containers), `scripts/pki-docs-check.sh`, CI call
  - Covers: AC-8
  - Depends on: T4
  - Done when: `scripts/pki-docs-check.sh` finds all seven headings and the documented export command output equals `pki/certs/root_ca.crt`; a reviewer follows one platform manually (noted in the PR).

- [ ] T12 Optional: metrics and advisory watch [P]
  - Files: `infra/step-ca/ca.json.tmpl`, `infra/step-ca/README.md`, dependency-update config
  - Covers: NFR-4 (not a v1 acceptance criterion)
  - Depends on: T4
  - Done when: either Prometheus metrics are verified on `lab-pki` and documented, or the README states they are unavailable in 0.30.2; image-update automation is configured or filed as a follow-up issue.

- [ ] T13 Capability close-out
  - Files: `docs/stack.md`, `specs/001-internal-ca/spec.md` (Status), top-level `README.md`
  - Covers: AC-1 to AC-13 (final verification)
  - Depends on: T4–T11
  - Done when: a fresh clone plus the documented bootstrap brings the stack up healthy, all smoke checks pass, `docs/stack.md` matches the pinned versions, and every AC is mapped to a passing check or documented manual step in the PR.

## AC coverage
AC-1 T4,T6 · AC-2 T5,T6 · AC-3 T5,T6 · AC-4 T3,T6,T8 · AC-5 T8 · AC-6 T4,T6 · AC-7 T3,T7 · AC-8 T11 · AC-9 T2,T3,T6 · AC-10 T4,T6 · AC-11 T4,T5,T6 · AC-12 T9 · AC-13 T10
