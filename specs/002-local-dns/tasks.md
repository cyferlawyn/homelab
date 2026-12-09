# Tasks 002: Local DNS for lab service names (*.lab.internal)
Spec: ./spec.md · Plan: ./plan.md · Research: ./research.md · Issue: #24
Legend: [ ] todo · [x] done · [P] parallelizable (no dependency on sibling [P] tasks)

- [x] T1 Validate plan assumptions (spike, no merged infra)
  - Files: `specs/002-local-dns/research-notes.md` (short findings; only if deviations) – otherwise PR comment
  - Covers: AC-2, AC-6, AC-10 (de-risks)
  - Depends on: none
  - Done when: a throwaway run confirms and records: (1) the exact `acl` rule form that allows `127.0.0.0/8` plus a CIDR list and refuses all others (REFUSED); (2) busybox 1.37.0 `nslookup` exits non-zero on NXDOMAIN/REFUSED; (3) `hosts` reply for `AAAA` on an A-only name (NODATA vs NXDOMAIN); (4) `sysctls: net.ipv4.ip_unprivileged_port_start=0` with `cap_drop: [ALL]` lets uid 65532 bind :53 (else `NET_BIND_SERVICE` fallback); (5) a LAN-IP publish preserves the client source address for `acl`; (6) CoreDNS `LICENSE` is Apache-2.0. Deviations are listed and, if any, sent back as a separate spec/plan PR.

- [x] T2 Scaffolding: ignores, env example, records and render script
  - Files: `.gitignore` (add `infra/coredns/rendered/`), `.env.example` (add `LAB_HOST_IPV4`, `LAB_HOST_IPV6`, `DNS_BIND_ADDR`, `DNS_ALLOWED_CIDR`, `DNS_UPSTREAM`, `COREFILE`, `DNS_NET_SUBNET` with the plan's defaults), `infra/coredns/records.txt` (`ca.lab.internal`, `sample.lab.internal`), `scripts/dns-render.sh`
  - Covers: AC-10, AC-12 (records live in git)
  - Depends on: T1
  - Done when: with `LAB_HOST_IPV4=192.0.2.10` `scripts/dns-render.sh` writes `infra/coredns/rendered/lab.hosts` atomically with one line per name (plus IPv6 lines only when `LAB_HOST_IPV6` is set), rejects an invalid name or IP with a non-zero exit, and is idempotent; `git check-ignore infra/coredns/rendered/lab.hosts .env` matches; `git ls-files` lists `.env.example` and no `.env` or `lab.hosts`; `shellcheck` and `yamllint .` clean.

- [x] T3 CoreDNS service with CI bootstrap hook
  - Files: `infra/coredns/{Dockerfile,compose.yaml,conf/Corefile,conf/Corefile.zone-only}`, `compose.yaml` (add `include:`), `scripts/ci/bootstrap.sh` (write the CI `.env`: host IP = runner primary address, `DNS_BIND_ADDR` the same, `DNS_ALLOWED_CIDR=172.31.53.0/24`; then run `scripts/dns-render.sh`)
  - Covers: AC-1, AC-10, FR-1, FR-2, FR-5, FR-6, NFR-3
  - Depends on: T2
  - Done when: after `scripts/ci/bootstrap.sh`, `docker compose up -d --wait` reports `coredns` healthy and `docker inspect -f '{{.State.Health.Status}}' coredns` prints `healthy`; the image builds from digest-pinned `FROM` lines; `docker compose config` shows pinned image tag, `restart: unless-stopped`, `json-file` logging with limits, healthcheck, `read_only`, `cap_drop: [ALL]`, `no-new-privileges`, `pids_limit`, `mem_limit`, port 53 udp+tcp published on `${DNS_BIND_ADDR:-127.0.0.1}` only, `lab-dns` network; `step-ca` and `pki-sample` still healthy (existing `scripts/pki-smoke.sh` unaffected); `yamllint` clean.

- [x] T4 Smoke test: resolution, compose assertions, CI wiring
  - Files: `scripts/dns-smoke.sh`, `scripts/dns-compose-check.sh` (healthcheck, `restart`, `logging`, no `latest`, `@sha256` on every `FROM`, `git ls-files` host-IP input checks), `scripts/ci/smoke.sh` (call both when present, with `dump` on failure)
  - Covers: AC-1, AC-2, AC-8, AC-9, AC-10
  - Depends on: T3
  - Done when: `scripts/dns-smoke.sh` passes locally and in the CI `smoke` job (via `scripts/ci/smoke.sh`), asserting from a pinned-busybox client container on `lab-dns` (separate from the DNS container) that `ca.lab.internal` and `sample.lab.internal` equal `LAB_HOST_IPV4` (and `AAAA` if set), that a client on `lab-pki` resolves `step-ca` and `pki-sample` to the addresses `docker inspect` reports, and that `scripts/pki-smoke.sh` still passes with `coredns` up; a negative test (an unpinned or `latest` image) makes `dns-compose-check.sh` fail; `shellcheck` clean.

- [x] T5 Record change without restart, and persistence across down/up [P]
  - Files: `scripts/dns-smoke.sh` (new test steps)
  - Covers: AC-4, AC-12
  - Depends on: T4
  - Done when: the smoke step records container IDs and `StartedAt` of all services, appends `probe.lab.internal` to `records.txt`, runs `scripts/dns-render.sh`, sees the name resolve within 15 s, and asserts IDs/start times are unchanged; then `docker compose up -d coredns` recreates only `coredns`; `records.txt` is restored afterwards (also on failure); after `docker compose down && docker compose up -d --wait` the original names resolve again.

- [x] T6 Offline resolution check [P]
  - Files: `scripts/dns-smoke.sh` (new test step)
  - Covers: AC-5
  - Depends on: T4
  - Done when: the smoke step starts a second CoreDNS from the same image and config on a throw-away `--internal` network, a pinned-busybox client on it resolves `ca.lab.internal` and `sample.lab.internal`, and the throw-away containers and network are removed afterwards.

- [x] T7 Bind address and no-open-resolver checks
  - Files: `scripts/dns-smoke.sh` (new test steps), `infra/coredns/conf/Corefile` (ACL adjustments if T1/CI show they are needed)
  - Covers: AC-6
  - Depends on: T4
  - Done when: `ss -lntu` shows `${DNS_BIND_ADDR}:53` (udp and tcp) and no wildcard `:53` from this service, and `docker port coredns` lists only that address; a client on the default bridge (outside `DNS_ALLOWED_CIDR`) asking the host IP for `example.com` and for `ca.lab.internal` gets REFUSED for both, while a client on `lab-dns` is answered (proving source-IP preservation). If source IPs are not preserved, the host-firewall fallback goes into the README (T9) and the PR says so.

- [x] T8 Forwarding modes: public names (a) and zone-only (b) [P]
  - Files: `scripts/dns-smoke.sh` (new test steps), `infra/coredns/conf/{Corefile,Corefile.zone-only}` and `infra/coredns/compose.yaml` (adjust only if needed; `COREFILE` selects the file)
  - Covers: AC-3
  - Depends on: T4
  - Done when: mode (a): a query for `example.com` through the lab DNS returns a non-empty answer (with retries; skipped with a printed notice only where the runner has no internet, never silently); mode (b): a second instance started with `COREFILE=Corefile.zone-only` answers lab names and gives no answer (REFUSED or NXDOMAIN) for a public name, and is removed afterwards.

- [x] T9 README and docs check, link from spec 001 docs
  - Files: `infra/coredns/README.md` (service/bootstrap, Adding a name, Client and router setup incl. both modes and the single-point-of-failure note, Port 53 coexistence, Troubleshooting, source-IP/firewall note, "never forward port 53 from the WAN"), `scripts/dns-docs-check.sh`, `infra/step-ca/README.md` (link to `infra/coredns/README.md` from the trust-install section), `scripts/ci/smoke.sh` (call the check)
  - Covers: AC-7, AC-11
  - Depends on: T4 (T7 and T8 for their documented outcomes)
  - Done when: `scripts/dns-docs-check.sh` finds the four headings in `infra/coredns/README.md` and the link in `infra/step-ca/README.md`, and exits non-zero in a negative test with a heading removed; a reviewer follows "Port 53 coexistence" on a host with a wildcard `:53` listener, or the PR lists it under Not verified; `shellcheck` clean.

- [ ] T10 Image update watch [P]
  - Files: `.github/dependabot.yml` (add an entry for `/infra/coredns`; this is not a workflow file)
  - Covers: NFR-3 (not an acceptance criterion)
  - Depends on: T3
  - Done when: `.github/dependabot.yml` lists `/infra/coredns` and `yamllint` passes; if the digest-pinned `FROM` lines are not covered by the ecosystem, the README states the manual update procedure instead.

- [ ] T11 Capability close-out
  - Files: `docs/stack.md`, `specs/002-local-dns/spec.md` (Status), top-level `README.md`
  - Covers: AC-1 to AC-12 (final verification)
  - Depends on: T4–T9
  - Done when: on a fresh clone, `.env` from `.env.example` plus `scripts/ci/bootstrap.sh` (or the documented bootstrap) and `docker compose up -d --wait` pass `scripts/dns-smoke.sh`; every AC has an automated check or a documented manual step (listed in the PR); `docs/stack.md` matches the final state; spec Status is Implemented.

## AC coverage
| AC | Tasks |
|----|-------|
| AC-1 | T3, T4 |
| AC-2 | T4 |
| AC-3 | T8 |
| AC-4 | T5 |
| AC-5 | T6 |
| AC-6 | T7 |
| AC-7 | T9 |
| AC-8 | T4 |
| AC-9 | T4 |
| AC-10 | T2, T3, T4 |
| AC-11 | T9 |
| AC-12 | T2, T5 |
