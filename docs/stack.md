# Stack inventory

Living list of components chosen for the lab. The Architect updates it in each plan PR; the Researcher reads it so new tools fit what is already here.

| Component | Purpose | Version | Spec | Notes |
|-----------|---------|---------|------|-------|
| step-ca (`smallstep/step-ca`) | Internal CA (online intermediate, ACME) | 0.30.2 | [001](../specs/001-internal-ca/spec.md) | Pinned by digest in plan; ADR [0001](adr/0001-internal-ca-step-ca.md); ACME provisioner only |
| step-cli (`smallstep/step-cli`) | One-shot PKI bootstrap, rotation, manual issuance | 0.31.0 | [001](../specs/001-internal-ca/spec.md) | Not a long-running service |
| Caddy (`caddy`) | Sample ACME client / HTTPS server | 2.11.9-alpine | [001](../specs/001-internal-ca/spec.md) | Client role only; reusable pattern for later services |
