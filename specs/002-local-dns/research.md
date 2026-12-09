# Research 002: Local DNS for lab service names
Spec: ./spec.md   ·   Date: 2026-12-09   ·   Status: Accepted

## Context & constraints
From [spec 002](./spec.md): authoritative `lab.internal` zone in versioned config (FR-2, FR-3), LAN IP from git-ignored input (FR-4), optional forwarding of other names (FR-5), LAN-only bind plus refusal for out-of-range clients (FR-6), offline operation (FR-7), port 53 coexistence (FR-8), healthcheck/log driver/pinned image (NFR-3), metrics desirable (NFR-4), small footprint (NFR-6), open source (NFR-7).
Stack today ([docs/stack.md](../../docs/stack.md)): step-ca, step-cli, Caddy. There is no DNS, SSO or metrics pipeline yet, so nothing needs reusing; the choice should stay small and not force a UI or database.

## Decision criteria
| # | Criterion | Weight | Why it matters here |
|---|-----------|--------|---------------------|
| 1 | Config as code (file-defined records, reload without UI/API) | 5 | FR-3 and success signal 3 are hard requirements. |
| 2 | Access control / no open resolver (bind address, source-range refusal) | 5 | FR-6, NFR-2, AC-6. |
| 3 | Footprint and simplicity (image size, moving parts, single-purpose) | 4 | NFR-6; one home server; fewer parts means fewer failure modes. |
| 4 | Container packaging (maintained image, pinnable tag/digest) | 4 | Constitution: pin images, no `latest`. |
| 5 | Maintenance health and security track record | 4 | A DNS service on the LAN must get patches. |
| 6 | Observability (logs, Prometheus metrics) | 2 | NFR-4 is "desirable". |
| 7 | Forwarding flexibility (upstream forward and/or zone-only mode) | 3 | FR-5 allows either mode; the plan decides. |
| 8 | License and exit cost | 2 | NFR-7; the records are plain data, so exit is cheap for any file-based tool. |

## Candidates
Access date for all sources below: 2026-12-09. Anything not fetched is marked `unverified`.

### A. CoreDNS
- Plugin-chain DNS server written in Go; `hosts`, `file`, `forward`, `acl`, `bind`, `prometheus` plugins.
- Latest release v1.15.0, published 21 October (year not shown on the page, `unverified`); release notes list seven CVEs fixed via the Go toolchain bump. [GitHub releases](https://github.com/coredns/coredns/releases/latest)
- Image `coredns/coredns`; `1.15.0` and `latest` share one digest, amd64 about 23.7 MB compressed. Docker Hub does not show an official-image badge, but it is the project's own repository. [Docker Hub tags](https://hub.docker.com/r/coredns/coredns/tags)
- `hosts` plugin rereads the file every 5 s by default (configurable); `*` matches exactly one label; without `fallthrough`, unmatched queries are not passed on. [hosts plugin](https://coredns.io/plugins/hosts/)
- `acl` plugin: allow/block/filter/drop by source CIDR and zone; `block` returns REFUSED; exports Prometheus counters when `prometheus` is enabled. Caveat: it sees the transport source IP only. [acl plugin](https://coredns.io/plugins/acl/)
- License: Apache-2.0 (general knowledge, `unverified` in this run).

### B. dnsmasq
- Small DNS forwarder/DHCP server in C. Latest release 2.93; its changelog lists CVE-2026-2291 (heap overwrite from long domain names) fixed in 2.93. The release date was not shown (`unverified`). [CHANGELOG](https://thekelleys.org.uk/dnsmasq/CHANGELOG), [project page](https://thekelleys.org.uk/dnsmasq/doc.html)
- License: GPL v2 or v3. [project page](https://thekelleys.org.uk/dnsmasq/doc.html)
- No official container image found; only community Alpine-based images, some stale. The Alpine v3.21 package is 2.90-r3, older than 2.93 and so predating the CVE fix. Owning a Dockerfile on the Alpine package is possible but adds a build step. [Alpine package](https://pkgs.alpinelinux.org/package/v3.21/main/x86_64/dnsmasq)
- `address=/…/ip`, `listen-address`, `local-service` and SIGHUP reload are known features but were not confirmed from the pages fetched here (`unverified`). No native Prometheus endpoint (`unverified`).

### C. Unbound
- Validating recursive resolver with `local-zone`/`local-data`. Latest release 1.26.3, published 09 Dec (year not shown, `unverified`). Notes list 11 CVEs fixed, mostly in DNS-over-QUIC, DNSCrypt and `fast_reload` paths that we would not use. [GitHub releases](https://github.com/NLnetLabs/unbound/releases/latest)
- License: BSD-style (general knowledge, `unverified`).
- No official Docker Hub image found: `hub.docker.com/_/unbound` returned 404. [Docker Hub](https://hub.docker.com/_/unbound)
- A recursive resolver first; `local-data` works but it is not a natural zone host.

### D. Technitium DNS Server
- Full DNS server with web UI and API. Latest release v15.6.2, 17 October (year not shown, `unverified`). [GitHub releases](https://github.com/TechnitiumSoftware/DnsServer/releases/latest)
- License (believed GPL-3.0) and image details are `unverified`.
- Records live in its own state, managed via UI or API. That conflicts with FR-3 unless wrapped in extra tooling.

## Scoring (1–5 per criterion)
| Criterion (weight) | CoreDNS | dnsmasq | Unbound | Technitium |
|--------------------|---------|---------|---------|------------|
| Config as code (5) | 5 | 5 | 4 | 1 |
| Access control (5) | 5 | 4 | 5 | 4 |
| Footprint/simplicity (4) | 4 | 5 | 4 | 2 |
| Container packaging (4) | 4 | 2 | 2 | 3 |
| Maintenance/security (4) | 4 | 3 | 4 | 3 |
| Observability (2) | 5 | 2 | 3 | 4 |
| Forwarding flexibility (3) | 5 | 4 | 3 | 5 |
| License/exit (2) | 5 | 4 | 5 | 3 |
| **Weighted total (max 145)** | **133** | **109** | **110** | **86** |

Notes on scores:
- CoreDNS: behaviour is one Corefile, so config-as-code, access control (`bind` plus `acl`) and flexibility (`forward` is optional, giving mode (a) or (b) from one image) all score high. It loses a point on footprint (Go binary, larger than dnsmasq) and one on packaging (no official-image badge seen).
- dnsmasq: lightest and simplest, but the only maintained route is our own Dockerfile, and the Alpine version we saw predates the CVE fix. A per-source REFUSED rule was not confirmed (`unverified`).
- Unbound: strong ACLs, but a weaker zone host, no confirmed maintained image, and a long recent CVE list (mostly in features we would not enable).
- Technitium: fails the hard requirement on UI/API-managed records.

## Rejected / out
- Technitium: records are managed via UI/API, which breaks FR-3 and the "no clicking" constraint.
- Unbound: no maintained official image found and the wrong shape (resolver, not zone host); reconsider only if DNSSEC validation becomes in scope.
- BIND9, Knot, PowerDNS: not evaluated in depth; heavier authoritative servers than one static zone needs (rationale only, not scored or sourced).

## Recommendation
**CoreDNS**, confidence **medium-high**. It is the only candidate that meets all three hard requirements from one small file: versioned records (`hosts` or `file`), a bind address, and source-range REFUSED (`acl`). It also exposes Prometheus metrics for later observability work. dnsmasq (109) and Unbound (110) are effectively tied for second, 23 to 24 points behind. dnsmasq is the simplest option but loses on image provenance and an unconfirmed per-source refusal; Unbound is the wrong shape (resolver, not zone host).

Direction for the plan (not a decision): publish port 53 on the lab LAN IP only; serve `lab.internal` from the `hosts` or `file` plugin; apply `acl` to the catch-all zone; default to FR-5 mode (a) with a configurable upstream `forward`, since it needs the fewest router changes. The plan must settle how the LAN IP (FR-4) gets into the records, since a hosts file does not expand environment variables: a small render step, or the Corefile `{$VAR}` syntax (`unverified`).

## What would change this decision
- A trustworthy maintained dnsmasq image appearing, or the owner accepting an own Dockerfile: dnsmasq becomes the lightest option.
- `acl` proving unreliable behind Docker's port-publish NAT (it sees the transport source IP): fall back on host bind address plus host firewall.
- DNSSEC validation or a full recursive resolver coming into scope: Unbound.

## Risks & exit strategy
- Source IP visibility through Docker NAT; the plan must test AC-6 from an out-of-range source or document it as a manual check.
- CoreDNS CVE fixes ride on Go toolchain bumps, so image tag updates must be tracked.
- `unverified` facts above (release years, licenses, Corefile variable syntax) need checking in the plan.
- Exit: records are plain data in git, so moving to dnsmasq or another server is a mechanical conversion; clients only see an IP.

## Decisions by the human
Approved by @cyferlawyn in the PR #33 review, 2026-12-09:
1. **CoreDNS accepted** (dnsmasq, which would need an own image build, not preferred).
2. **Forwarding mode (a) confirmed** as the plan's default: lab DNS forwards public names to a configurable upstream.
