# Stack inventory

Living list of components chosen for the lab. The Architect updates it in each plan PR; the Researcher reads it so new tools fit what is already here.

| Component | Purpose | Version | Spec | Notes |
|-----------|---------|---------|------|-------|
| step-ca (`smallstep/step-ca`) | Internal CA (online intermediate, ACME) | 0.30.2 | [001](../specs/001-internal-ca/spec.md) | Pinned by digest in plan; ADR [0001](adr/0001-internal-ca-step-ca.md); ACME provisioner only |
| step-cli (`smallstep/step-cli`) | One-shot PKI bootstrap, rotation, manual issuance | 0.31.0 | [001](../specs/001-internal-ca/spec.md) | Not a long-running service |
| Caddy (`caddy`) | Sample ACME client / HTTPS server | 2.11.9-alpine | [001](../specs/001-internal-ca/spec.md) | Client role only; reusable pattern for later services |
| Caddy (`caddy`) as `ingress` | LAN-only TLS reverse proxy for `<name>.lab.internal`; per-service route files; per-name ACME (http-01) from step-ca | 2.11.9-alpine | [003](../specs/003-reverse-proxy/spec.md) | Same digest as the 001 sample; ADR [0003](adr/0003-ingress-caddy.md); also runs the `hello` sample backend (`hello.lab.internal`) |
| curl (`curlimages/curl`) | Throw-away CI test client (`curl --cacert`) | to be pinned in plan 003 T6 | [003](../specs/003-reverse-proxy/spec.md) | Tag/digest looked up at implementation; not a compose service |
| CoreDNS (`coredns/coredns`) | LAN DNS: authoritative `lab.internal`, optional forwarding | 1.15.0 | [002](../specs/002-local-dns/spec.md) | Digest-pinned in plan; local image on busybox for the healthcheck; ADR [0002](adr/0002-local-dns-coredns.md) |
| BusyBox (`busybox`) | Shell/`nslookup` base of the CoreDNS image and CI test clients | 1.37.0 | [002](../specs/002-local-dns/spec.md) | Pinned by digest in plan |
