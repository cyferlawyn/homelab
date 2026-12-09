# ADR 0002: CoreDNS for lab DNS, published on the LAN IP, records rendered from git
Status: Proposed (tool choice approved with research 002; topology proposed in plan 002)   ·   Date: 2026-12-09   ·   Spec: [002](../../specs/002-local-dns/spec.md)

## Context
Spec 002 needs LAN clients to resolve `*.lab.internal` from versioned config, LAN-only, offline-capable, with optional forwarding of public names.

## Decision
1. Use **CoreDNS 1.15.0** (research 002: 133 vs 110/109 for the next candidates), pinned by digest, with `hosts`, `acl`, `forward` and `prometheus`.
2. Build a thin local image: upstream binary copied onto a digest-pinned `busybox:1.37.0`, so a healthcheck is possible (upstream is distroless). Run non-root with the unprivileged-port sysctl.
3. Publish 53/udp+tcp on a specific LAN IP only; `acl` additionally refuses sources outside `DNS_ALLOWED_CIDR`. No `network_mode: host`.
4. Names live in `records.txt`; a render script injects the git-ignored host IP into `rendered/lab.hosts`, which `hosts` reloads live (no restart).
5. Forwarding mode (a) by default (public names to a configurable upstream); `Corefile.zone-only` for mode (b).
6. Lab containers do not use this DNS; Docker's embedded DNS stays authoritative inside Docker networks.

## Consequences
- + One small config set meets FR-3/FR-6/FR-7; no UI, no state; the mode switch is one variable.
- + A specific-IP bind avoids the systemd-resolved stub conflict without touching the host.
- − We maintain a short Dockerfile and two base digests.
- − Mode (a) makes the lab host a single point of failure for client DNS.
- − `acl` depends on Docker preserving client source IPs; verified in CI, host firewall is the fallback.

## Alternatives
dnsmasq (needs own image; per-source refusal unconfirmed), Unbound, Technitium – see research 002.
