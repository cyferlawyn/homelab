# ADR 0001: step-ca as the lab CA, with an offline root imported from outside the stack
Status: Accepted (tool choice approved by merge of research 001; topology proposed in plan 001)   ·   Date: 2026-12-08   ·   Spec: [001](../../specs/001-internal-ca/spec.md)

## Context
Spec 001 requires an offline, ACME-capable, two-tier CA in Docker Compose, with the root key absent from the running host (FR-5, FR-6).

## Decision
1. Use **smallstep/step-ca** (research 001, score 4.35 vs OpenBao 3.70), pinned `0.30.2` by digest, ACME provisioner only.
2. Generate root and intermediate with a one-shot `step-cli` container on the operator machine; write the root key to a directory outside the repo (operator moves it offline); give step-ca only the root certificate and the password-encrypted intermediate key as Docker secrets. Do **not** use the image's `DOCKER_STEPCA_INIT_*` auto-init (it creates the root inside the CA container).
3. Put CA and ACME clients on an `internal: true` network `lab-pki`; no published CA port.
4. One-off certificates via offline signing with the intermediate key, not an additional provisioner.

## Consequences
- + Meets FR-6/AC-7 by construction; standard PEM files keep the exit to OpenBao cheap.
- − Bootstrap and intermediate rotation need the operator to supply the offline root key; a lost root key means re-trusting a new root on all clients.
- − step-ca has no revocation or metrics guarantees in v1 (accepted by spec/owner).

## Alternatives
OpenBao PKI (fallback), Caddy PKI, CFSSL, EJBCA CE – see research.md.
