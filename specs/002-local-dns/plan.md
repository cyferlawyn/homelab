# Plan 002: Local DNS for lab service names (*.lab.internal)
Spec: ./spec.md   ·   Research: ./research.md (CoreDNS accepted, binding; forwarding mode (a) confirmed)   ·   Issue: #24

## Architecture overview
One CoreDNS container, published on the lab host's **LAN IP only** (port 53 udp+tcp). Two server blocks in one versioned Corefile:
- `lab.internal` is served authoritatively by the `hosts` plugin from a file **rendered** from the versioned name list plus the git-ignored host IP. It never falls through, so lab names are never leaked upstream and unknown `*.lab.internal` names answer NXDOMAIN.
- `.` (everything else) is forwarded to a configurable upstream (mode (a), least friction: clients only need the lab DNS as resolver, no per-domain router rules). A zone-only Corefile (mode (b)) ships beside it and is selected by one variable.
- An `acl` rule in both blocks allows only loopback and `DNS_ALLOWED_CIDR` and REFUSES everyone else (no open resolver).

CoreDNS is **not** attached to `lab-pki`, and no container is pointed at it. Docker's embedded DNS and the CA's http-01 validation over aliases are untouched (FR-9, FR-10).

```mermaid
flowchart LR
  subgraph Git["git (versioned)"]
    RN[infra/coredns/records.txt<br/>names only]
    CF[infra/coredns/conf/Corefile<br/>Corefile.zone-only]
  end
  subgraph Local["git-ignored"]
    ENV[.env: LAB_HOST_IPV4/IPV6,<br/>DNS_BIND_ADDR, DNS_ALLOWED_CIDR, DNS_UPSTREAM]
    RH[infra/coredns/rendered/lab.hosts]
  end
  RN --> R[scripts/dns-render.sh]
  ENV --> R --> RH
  subgraph Compose["docker compose"]
    D[coredns :53<br/>hosts + acl + forward + prometheus]
    PKI[lab-pki: step-ca, pki-sample<br/>Docker embedded DNS, unchanged]
  end
  CF --> D
  RH -->|mount dir, reload 5s| D
  ENV --> D
  L[LAN client / router] -->|udp+tcp 53 on LAN IP only| D
  D -->|public names, mode a| UP[(upstream resolver)]
  D -. no link .- PKI
```

Flow: operator copies `.env.example`, sets host IP/CIDR/upstream → `scripts/dns-render.sh` → `docker compose up -d --wait` → LAN clients (or the router's DHCP) use `<lab-ip>` as DNS.

## Services & images (pinned versions)
Looked up 2026-12-09 on Docker Hub / GitHub.

| Service | Image | Role |
|---|---|---|
| `coredns` | local build `homelab/coredns:1.15.0` from `infra/coredns/Dockerfile` | DNS server (research 002) |
| (build stage) | `coredns/coredns:1.15.0@sha256:0a9d8c8ddf34347eb59aad9a8784f0710de88d6d112726d11d271f9bc6daca26` | Source of the `/coredns` binary (multi-arch index digest; tag updated 2026-10-21, matches latest release v1.15.0) |
| (runtime base) | `busybox:1.37.0@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec` | Shell + `nslookup` for the healthcheck and CI test clients |

**Why a derived image:** upstream's final stage is `gcr.io/distroless/static-debian12:nonroot` (GitHub `v1.15.0/Dockerfile`, fetched 2026-12-09): no shell, no `nslookup`, so a Compose healthcheck is impossible. The Dockerfile is a few lines (`FROM busybox@…`, `COPY --from=<coredns pin> /coredns /coredns`, `ENTRYPOINT`), installs no packages, and pins both bases by digest. The copy drops the upstream `cap_net_bind_service` file capability, so the container runs as `65532:65532` with `sysctls: net.ipv4.ip_unprivileged_port_start=0` and `cap_drop: [ALL]` (the sysctl is namespaced to the container). See [ADR 0002](../../docs/adr/0002-local-dns-coredns.md).

CoreDNS license (Apache-2.0) was `unverified` in research; the implementer confirms it from the repo's `LICENSE` in task 1. CoreDNS CVE fixes ride on Go bumps, so the image update watch from spec 001 T12 is extended to the CoreDNS and busybox pins.

## Networks, ports, DNS names
- `lab-dns`: normal bridge, subnet `${DNS_NET_SUBNET:-172.31.53.0/24}` (fixed so CI and `acl` agree; overridable on collision). Only `coredns` joins; it needs egress for the upstream in mode (a).
- Published ports: `${DNS_BIND_ADDR:-127.0.0.1}:53:53/udp` and `/tcp`. Never `0.0.0.0`. The default is loopback, so a clone without `.env` is safe.
- Optional metrics: `127.0.0.1:9153:9153` (loopback only, Prometheus format).
- Names: `ca.lab.internal`, `sample.lab.internal` (and later ones) → `LAB_HOST_IPV4` (+ `AAAA` from `LAB_HOST_IPV6` if set). The same names stay Docker aliases on `lab-pki` for container traffic.
- **Port 53 coexistence (FR-8):** systemd-resolved's stub listens only on `127.0.0.53/54`, so binding the **specific LAN IP** needs no change to the host resolver. The README documents `ss -lntup 'sport = :53'` to find a wildcard listener (e.g. dnsmasq from libvirt/NetworkManager) and two fixes (restrict it to other interfaces, or disable it), plus how the lab host itself resolves lab names (point `resolved` at `<lab-ip>`, or `/etc/hosts`).
- **Router/DHCP (FR-5):** mode (a): hand out the lab host IP as DNS server; upstream stays configurable. Mode (b): `COREFILE=Corefile.zone-only` plus a per-domain forward for `lab.internal` on the router. Neither is configured by this capability. If the lab host is down, mode (a) clients lose DNS unless the router also hands out a secondary; the README says so.

## Volumes & persistence
No named volumes: the service is stateless. Read-only bind mounts: `infra/coredns/conf/` → `/etc/coredns` (Corefiles, versioned) and `infra/coredns/rendered/` → `/etc/coredns-rendered` (`lab.hosts`, git-ignored, regenerated by the render script). The directory (not the file) is mounted so the script's atomic replace is seen. Root FS `read_only: true`, `tmpfs: /tmp`.

## Secrets & config
No secrets. Host-specific values come from git-ignored `.env` (committed `.env.example` extended; FR-4, NFR-1):

| Variable | Default | Meaning |
|---|---|---|
| `LAB_HOST_IPV4` | `127.0.0.1` | Address all names resolve to (set for real use) |
| `LAB_HOST_IPV6` | empty | Optional; adds `AAAA` records |
| `DNS_BIND_ADDR` | `127.0.0.1` | Host address port 53 is published on (set to the LAN IP) |
| `DNS_ALLOWED_CIDR` | `127.0.0.0/8` | Space-separated client ranges allowed to query (set to the LAN subnet) |
| `DNS_UPSTREAM` | `1.1.1.1 9.9.9.9` | Mode (a) forwarders; the owner may set the router IP instead |
| `COREFILE` | `Corefile` | `Corefile` (mode a) or `Corefile.zone-only` (mode b) |
| `DNS_NET_SUBNET` | `172.31.53.0/24` | `lab-dns` subnet |

Records: `infra/coredns/records.txt` holds one FQDN per line (comments allowed). `scripts/dns-render.sh` (`set -euo pipefail`, shellcheck-clean) validates the names, then writes `rendered/lab.hosts` atomically as `<ipv4> <name>` (and `<ipv6> <name>`). The Corefile uses `{$VAR}` substitution (documented at coredns.io/manual/toc, 2026-12-09) for the CIDR/upstream, and always adds `127.0.0.0/8` itself so the healthcheck works.

Corefile sketch (final text at implementation):
```
(guard) {
  acl {
    allow net 127.0.0.0/8 {$DNS_ALLOWED_CIDR}
    block
  }
}
lab.internal:53 {
  import guard
  hosts /etc/coredns-rendered/lab.hosts { reload 5s ; ttl 300 }   # no fallthrough
  errors ; log ; prometheus :9153
}
.:53 { import guard ; forward . {$DNS_UPSTREAM} ; cache 30 ; errors ; log }
```
The `acl` rule syntax and the `block`-all catch-all are to be confirmed against the plugin page in task 1 (research cites the plugin; exact rule form not yet exercised).

**Adding a name (FR-3, AC-4):** edit `records.txt`, run `scripts/dns-render.sh`; `hosts` rereads within 5 s, no restart. Corefile or `.env` changes: `docker compose up -d coredns` (recreates only that service).

## Security considerations
- Not an open resolver: bind to the LAN IP (NFR-2) **and** `acl` refusing sources outside `DNS_ALLOWED_CIDR` (FR-6), as defence in depth if the router ever forwards port 53. The README says never to forward port 53 from the WAN.
- `acl` sees only the transport source IP. Docker publishes via DNAT, which should preserve LAN client addresses; CI verifies this on the runner (AC-6) and the README gives the manual check from a LAN device. If a setup hides the source, fall back to host firewall rules (documented, not silently skipped).
- The zone block has no `fallthrough`: lab names never go upstream and upstream cannot answer for the zone. Unknown lab names get NXDOMAIN.
- Hardening: `read_only`, `cap_drop: [ALL]`, `no-new-privileges`, non-root, `pids_limit`, `mem_limit`.
- No secrets in the repo; `.env` and `rendered/` git-ignored; only `*.example` committed (AC-10). DNSSEC is out of scope per spec.

## Observability (metrics, logs, healthchecks)
- Healthcheck: `nslookup ca.lab.internal 127.0.0.1` exits 0 (`interval 10s`, `timeout 5s`, `retries 3`, `start_period 5s`). It exercises the `hosts` zone and the loopback ACL allowance. Task 1 validates that busybox `nslookup` exits non-zero on NXDOMAIN/REFUSED.
- `restart: unless-stopped`; `logging: json-file`, `max-size 10m`, `max-file 3`; `log` and `errors` plugins feed `docker compose logs coredns` (NFR-4). `mem_limit: 64m`.
- Metrics: `prometheus` plugin on `:9153`, published to loopback only; `acl` counters appear there. No Prometheus server exists yet; scraping is for a future observability spec.

## Test / validation strategy (maps to ACs)
`scripts/dns-smoke.sh` (shellcheck-clean) is called from `scripts/ci/smoke.sh`; `scripts/ci/bootstrap.sh` writes the CI `.env` (host IP = runner's primary address, `DNS_BIND_ADDR` the same, `DNS_ALLOWED_CIDR=172.31.53.0/24`) and runs `dns-render.sh`. CI clients are pinned-busybox containers (`nslookup`), so no new tool is needed on the runner.

| AC | Validation |
|---|---|
| AC-1 | CI: `docker compose up -d --wait`; `docker inspect -f '{{.State.Health.Status}}' coredns` = `healthy`. |
| AC-2 | CI: a client container on `lab-dns` (separate from the DNS container) queries `<host-ip>:53`; assert `ca.lab.internal` and `sample.lab.internal` = `LAB_HOST_IPV4`, and `AAAA` if `LAB_HOST_IPV6` is set. Manual (README): `dig +short ca.lab.internal @<lab-ip>` from a real LAN device. |
| AC-3 | Mode (a): CI queries `example.com` through the lab DNS with retries; non-empty answer (manual check where CI has no internet). Mode (b): the README documents the router per-domain forward; CI starts a `Corefile.zone-only` instance and asserts lab names answer while a public name does not; the router check is manual. |
| AC-4 | CI: record container IDs and `StartedAt` of all services; append `probe.lab.internal` to `records.txt`, run `dns-render.sh`, poll ≤ 15 s until it resolves; assert IDs/start times unchanged (CoreDNS included); then `docker compose up -d coredns` and assert only `coredns` was recreated. Revert the file afterwards. |
| AC-5 | CI: start a second CoreDNS from the same image/config on a throw-away `--internal` network; a client on it resolves `ca.lab.internal` with no egress. |
| AC-6 | CI: `ss -lntu` shows `${DNS_BIND_ADDR}:53` and no wildcard `:53`; `docker port coredns` likewise. A client on the default bridge (source outside `DNS_ALLOWED_CIDR`) asks the host IP for `example.com` and `ca.lab.internal`: both REFUSED. A client on `lab-dns` is answered, which also proves source-IP preservation. Manual: the same from a LAN device outside the CIDR. |
| AC-7 | CI: `scripts/dns-docs-check.sh` asserts the README heading "Port 53 coexistence". Manual: following it on a host with a wildcard :53 listener lets the service bind. |
| AC-8 | CI: a client on `lab-pki` resolves `step-ca` and `pki-sample` by Docker name to the addresses `docker inspect` reports. |
| AC-9 | CI: the existing `scripts/pki-smoke.sh` runs in the same stack with `coredns` up and passes (ACME for `sample.lab.internal`, `curl --cacert`). |
| AC-10 | CI: `scripts/dns-compose-check.sh` over `docker compose config` asserts healthcheck, `restart`, `logging` and no `latest`, plus `@sha256` on every `FROM` in `infra/coredns/Dockerfile`; yamllint; gitleaks; `git ls-files` has `.env.example` and no `.env` or `rendered/lab.hosts`. |
| AC-11 | CI: `dns-docs-check.sh` greps the README headings (Adding a name, Client and router setup, Port 53 coexistence, Troubleshooting) and that the spec 001 trust-install docs link to `infra/coredns/README.md`. |
| AC-12 | CI: `docker compose down && docker compose up -d --wait`; names still resolve (`rendered/` survives `down`; a clean clone re-renders in bootstrap). |

## Alternatives considered & decisions (→ ADR)
- Tool: CoreDNS per research → [ADR 0002](../../docs/adr/0002-local-dns-coredns.md).
- Forwarding mode: (a) chosen (owner confirmed); (b) kept as a ready Corefile. Rejected default: forward everything via the router (couples lab names to router features).
- Records with the IP: inline `hosts { {$IP} name }` in the Corefile (rejected: name changes would need a container restart) vs. rendered hosts file with live reload (chosen). `file` plugin zone (rejected: SOA serials for no benefit).
- `network_mode: host` + `bind` (rejected: drops isolation; a LAN-IP publish gives the same exposure).
- Upstream distroless image as-is (rejected: no healthcheck possible) vs. thin busybox-based image (chosen).
- Auto-registration from Docker events: out of scope (follow-up).

## Risks
- `acl` source IP behind Docker NAT (research risk): tested in CI (AC-6); host firewall is the documented fallback.
- Busybox `nslookup` exit codes/REFUSED output and the exact `acl` rule form are unverified; task 1 checks. Fallback: a pinned alpine client with `bind-tools` built in CI.
- Whether `hosts` answers NODATA or NXDOMAIN for `AAAA` on an A-only name is unverified; task 1 checks and the render script/README adapt.
- If the `ip_unprivileged_port_start` sysctl is rejected, fall back to `cap_add: [NET_BIND_SERVICE]` as `step-ca` does.
- Mode (a) makes the lab host a single point of failure for client DNS: documented.
- `DNS_NET_SUBNET` may collide with the owner's networks: overridable.

## NEEDS CLARIFICATION
None.
