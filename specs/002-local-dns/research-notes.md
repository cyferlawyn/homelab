# 002 Local DNS – T1 spike findings (2026-12-09)

Throw-away run on the CI runner: CoreDNS 1.15.0 (digest-pinned) copied into busybox 1.37.0 (digest-pinned), Corefile as in `plan.md`, published on the runner's primary address, clients are pinned busybox containers.

| # | Question | Result |
|---|----------|--------|
| 1 | `acl` rule form | Confirmed: `acl { allow net 127.0.0.0/8 <cidr…> ; block }` allows listed nets and answers **REFUSED** to all others (A query for `example.com` and `ca.lab.internal`). |
| 2 | busybox `nslookup` exit code | Confirmed non-zero (1) on REFUSED and on SERVFAIL; 0 on a successful answer. |
| 3 | `AAAA` for an A-only name | **NODATA** (empty answer, NOERROR); `nslookup` exits 0, so assertions must check for an empty address list, not the exit code. |
| 4 | Port 53 as uid 65532 with `cap_drop: [ALL]` | Works with `sysctls: net.ipv4.ip_unprivileged_port_start=0` and `no-new-privileges`, **but only if the binary has no file capability**. A plain `COPY --from=<coredns> /coredns` keeps upstream's `cap_net_bind_service` file capability and the container then fails with `exec /coredns: operation not permitted`. Fix: in the Dockerfile copy to a temp path and rewrite it (`cat /tmp/coredns > /coredns && chmod 0755 /coredns && rm /tmp/coredns`). |
| 5 | Source IP preserved on a LAN-IP publish | **Not preserved for clients on the same host.** Queries from any container (default bridge or `lab-dns`) arrive at CoreDNS as the `lab-dns` gateway (`172.31.53.1`). Off-host LAN sources were not testable on the runner; the README must still give the manual check. |
| 6 | CoreDNS licence | Apache-2.0 (`LICENSE` at tag v1.15.0, fetched 2026-12-09). |

## Deviations from the plan (for T3/T4/T7 and a spec/plan follow-up)

1. **Unknown `*.lab.internal` names answer SERVFAIL, not NXDOMAIN** (the `hosts` block has no `fallthrough`; observed also for the in-container healthcheck query). Still non-zero for `nslookup`. Spec/plan text saying NXDOMAIN should say "no answer (SERVFAIL)", or add `fallthrough` plus an `template`/`rcode` block in T3 if NXDOMAIN is required.
2. **Dockerfile must strip the file capability** (finding 4); T3 uses the rewrite above.
3. **AC-6 test design (T7):** same-host clients are seen as `172.31.53.1`, so the planned "bridge client REFUSED / `lab-dns` client answered" cannot discriminate. Proposed: CI sets `DNS_ALLOWED_CIDR` to a range that **includes** `172.31.53.0/24` for the positive tests (T4), and T7 starts a second instance whose allowed range excludes it (e.g. `192.0.2.0/24`) and asserts REFUSED for `example.com` and `ca.lab.internal` from a client container, plus the in-container loopback query still answers. Real source-IP preservation for LAN clients stays a documented manual check (README, T9) with the host-firewall fallback.
4. Mode (a) forwarding (`example.com` via `1.1.1.1 9.9.9.9`) works from the runner.
