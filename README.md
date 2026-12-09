# homelab
Docker Compose based Home Lab, built by an agentic, spec-driven software factory (Claude Code + GitHub Actions).
See [docs/factory.md](docs/factory.md) and [CLAUDE.md](CLAUDE.md).

## Quick start

```sh
cp .env.example .env              # adjust lifetimes, hostnames, PKI_OFFLINE_DIR
scripts/pki-bootstrap.sh          # one-off: creates root + intermediate (root key goes to PKI_OFFLINE_DIR, outside the repo)
scripts/dns-render.sh             # renders infra/coredns/records.txt into the DNS zone (set LAB_HOST_IPV4 in .env first)
docker compose up -d --wait
scripts/pki-smoke.sh              # optional: verifies the CA capability end to end
scripts/dns-smoke.sh              # optional: verifies local DNS end to end
scripts/ingress-render.sh         # renders ingress routes and DNS aliases (run before compose up when routes change)
scripts/ingress-smoke.sh          # optional: verifies the TLS ingress end to end
```

`pki/` and the root key directory are generated per clone and git-ignored. Move the root key directory to offline storage after bootstrap.

## Capabilities

| Spec | Capability | Docs |
|------|------------|------|
| [001](specs/001-internal-ca/spec.md) | Internal CA (step-ca, ACME) and sample HTTPS service | [step-ca](infra/step-ca/README.md), [pki-sample](infra/pki-sample/README.md) |
| [002](specs/002-local-dns/spec.md) | Local DNS for `*.lab.internal` (CoreDNS) | [coredns](infra/coredns/README.md) |
| [003](specs/003-reverse-proxy/spec.md) | TLS reverse proxy ingress for `<name>.lab.internal` (Caddy) | [ingress](infra/ingress/README.md), [hello](infra/hello/README.md) |

To trust the lab root on a client device, see [Trust the lab root](infra/step-ca/README.md#trust-the-lab-root).

Component versions: [docs/stack.md](docs/stack.md).
