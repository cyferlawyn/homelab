# Tasks 003: Reverse proxy and TLS ingress for lab services
Spec: ./spec.md · Plan: ./plan.md · Research: ./research.md · Issue: #39
Legend: [ ] todo · [x] done · [P] parallelizable (no dependency on sibling [P] tasks)

Note: the spec's `sample.lab.internal` in the ACs is served as `hello.lab.internal` (see plan, "Sample name"); the spec amendment is a separate spec PR and is not part of these tasks. "The sample route" below means `hello.lab.internal`.

- [x] T1 Validate plan assumptions (spike, no merged infra)
  - Files: `specs/003-reverse-proxy/research-notes.md` (short findings; only if deviations), otherwise a PR comment
  - Covers: AC-6, AC-8, AC-11 (de-risks)
  - Depends on: none
  - Done when: a throw-away run against the pinned Caddy image and the running step-ca confirms and records: (1) `docker network disconnect/connect --alias lab-pki ingress` adds an alias without dropping published ports; (2) `caddy reload` under a request loop against an existing route yields zero failed requests; (3) the global `acme_ca` + `acme_ca_root` options obtain a per-name http-01 certificate from step-ca; (4) behaviour for an unknown `Host` on :80 and :443 (handshake failure vs empty 200); (5) `forward_auth` is built into the stock image; (6) `metrics` on an internal-only listener works (optional; dropped if not). Deviations are listed and, if any, sent back as a separate spec/plan PR (fallback: recreate the ingress on new names, which breaks AC-6).

- [ ] T2 Scaffolding: ignores, env example, DNS names and render script
  - Files: `.gitignore` (add `infra/ingress/rendered/`), `.env.example` (add `INGRESS_BIND_ADDR`, default `127.0.0.1`), `infra/coredns/records.txt` (add `hello.lab.internal`, `auth-demo.lab.internal`), `scripts/ingress-render.sh`
  - Covers: AC-7, AC-13 (host input only as `*.example`), FR-6, FR-8
  - Depends on: T1
  - Done when: with two example route files under `infra/*/ingress.caddy`, `scripts/ingress-render.sh` writes `infra/ingress/rendered/routes.d/*.caddy` and `rendered/compose.aliases.yaml` (one `lab-pki` alias per name) atomically and idempotently; it rejects a site address outside `*.lab.internal`, a wildcard site, and a name missing from `records.txt` with a non-zero exit; it warns when `INGRESS_BIND_ADDR` differs from `LAB_HOST_IPV4`; `git check-ignore infra/ingress/rendered/routes.d/x.caddy .env` matches; `git ls-files` lists `.env.example` and no `.env` or rendered files; `shellcheck` and `yamllint .` clean.

- [ ] T3 Ingress service, `hello` backend and sample route, with CI hook
  - Files: `infra/ingress/{compose.yaml,Caddyfile}`, `infra/hello/{compose.yaml,Caddyfile,ingress.caddy}`, `compose.yaml` (add `include:` for the ingress, hello and the rendered alias file as `path: [a, b]`; the render must run first, see `scripts/ci/bootstrap.sh`), `scripts/ci/bootstrap.sh` (append: set `INGRESS_BIND_ADDR` to the runner IP in the CI `.env`, run `scripts/ingress-render.sh`; must leave the existing DNS lines working)
  - Covers: AC-1, AC-2, AC-3, AC-5, AC-12 (service exists), FR-1, FR-2, FR-3, FR-4, FR-5, FR-9, NFR-2, NFR-4
  - Depends on: T2
  - Done when: after `scripts/ci/bootstrap.sh`, `docker compose up -d --wait` reports `ingress` and `hello` healthy; `docker compose config` shows the pinned image tag and digest, `restart: unless-stopped`, `json-file` logging with limits, healthcheck, `read_only`, `cap_drop: [ALL]` + `NET_BIND_SERVICE`, `no-new-privileges`, `pids_limit`, `mem_limit`, 80/443 published on `${INGRESS_BIND_ADDR:-127.0.0.1}` only, `ingress-data` volume, networks `lab-pki`, `lab-edge`, `lab-backend` (internal), no ports on `hello`; a pinned-image client run by hand with `curl --cacert pki/certs/root_ca.crt https://hello.lab.internal` returns 200 and `curl -sI http://hello.lab.internal` returns a 3xx to `https://`; `step-ca`, `pki-sample` and `coredns` stay healthy and `scripts/pki-smoke.sh` and `scripts/dns-smoke.sh` still pass; `yamllint` clean. (Adds the first ingress `compose.yaml`, so the bootstrap change ships with it.)

- [ ] T4 Smoke test: TLS, redirect, unknown host, logs, restart, CI wiring
  - Files: `scripts/ingress-smoke.sh` (looks up and pins the `curlimages/curl` tag and digest, recorded in the script header), `scripts/ci/smoke.sh` (call it when present, with `dump` on failure)
  - Covers: AC-1, AC-2, AC-3, AC-5, AC-8, AC-12, AC-15
  - Depends on: T3
  - Done when: `scripts/ingress-smoke.sh` passes locally and in the CI `smoke` job via `scripts/ci/smoke.sh`, asserting from a throw-away pinned client container on `lab-dns` (using `--dns $DNS_BIND_ADDR`, root mounted read-only, no `-k`): `ingress` is `healthy`; `https://hello.lab.internal` returns 200 with the expected body; `openssl s_client -verify_return_error -CAfile` exits 0 and `x509 -issuer -startdate -enddate` shows the lab intermediate and a valid window; `http://` returns a 3xx with `Location: https://hello.lab.internal/`; `https://unknown.lab.internal` fails the handshake (or returns a defined error) and plain HTTP to it never returns the hello body (adds a `respond 421` catch-all to the Caddyfile if T1 shows another default); `docker compose logs ingress` contains `hello.lab.internal` after a request; after `docker compose down && up -d --wait` AC-2 and AC-3 pass again; a negative test (wrong `--cacert`) makes the check fail; `shellcheck` clean.

- [ ] T5 Compose and bind-address checks [P]
  - Files: `scripts/ingress-compose-check.sh`, `scripts/ci/smoke.sh` (call it)
  - Covers: AC-9, AC-13, NFR-1, NFR-3, NFR-4
  - Depends on: T3
  - Done when: the script passes on `docker compose config --format json` asserting for `ingress` and `hello`: healthcheck, `restart`, `logging.driver`, image pinned by tag and `@sha256`, no `latest`; no service other than `ingress`, `coredns`, `pki-sample` has `ports`; `ingress` publishes only 80 and 443 on `INGRESS_BIND_ADDR`; `Caddyfile` contains only global options, the HTTP redirect and the `import` line; `ss -lnt` and `docker port ingress` show 80/443 only on that address (no wildcard) where checkable; `git ls-files` has no `.env` and only `*.example` host input; negative tests (an unpinned or `latest` image, a wildcard publish) make it fail; `shellcheck` clean.

- [ ] T6 Reload script and route-addition test
  - Files: `scripts/ingress-reload.sh`, `scripts/ingress-smoke.sh` (new test steps), `infra/coredns/records.txt` (permanent `route-test.lab.internal` or temporary, decided here and noted in the PR)
  - Covers: AC-6, AC-7, FR-7
  - Depends on: T4 (T1 findings)
  - Done when: `scripts/ingress-reload.sh` renders, hot-attaches new `lab-pki` aliases to the running ingress and runs `caddy reload`, and is idempotent; the smoke step records `.Id` and `.State.StartedAt` of all containers, writes a temporary `infra/route-test/ingress.caddy` (and DNS record via `dns-render.sh`), runs the reload while a background request loop hits `hello.lab.internal` and records zero failures, sees `route-test.lab.internal` return 200 over verified TLS, asserts all container IDs and start times are unchanged, asserts `git diff --name-only` lists no `infra/ingress/Caddyfile`, then removes the temporary files again (also on failure) and reloads; `shellcheck` clean.

- [ ] T7 Forward-auth readiness demo [P]
  - Files: `infra/hello/Caddyfile` (auth stub on :8081 answering 401), `infra/hello/auth-demo.ingress.caddy` (route `auth-demo.lab.internal` with `forward_auth hello:8081`; the render script picks up `infra/*/*ingress.caddy`), `scripts/ingress-render.sh` (glob adjustment if needed), `scripts/ingress-smoke.sh` (new test step)
  - Covers: AC-11, FR-10
  - Depends on: T4
  - Done when: the smoke step asserts `https://auth-demo.lab.internal` returns 401 through the ingress while `https://hello.lab.internal` still returns 200 (no auth enforced on default routes); the route file comment states that real enforcement belongs to the SSO spec; `docker compose config` shows the stub exposes no host port.

- [ ] T8 Offline check [P]
  - Files: `infra/ingress/compose.offline-test.yaml` (override: ingress and client on internal-only networks), `scripts/ingress-smoke.sh` (new test step)
  - Covers: AC-10, NFR-6
  - Depends on: T4
  - Done when: the smoke step brings the override up (throw-away project), a client on the internal network reaches the sample route and gets 200 with `--cacert`, and the ingress has a certificate issued by step-ca with no egress network attached; throw-away containers and networks are removed afterwards; `yamllint` clean.

- [ ] T9 Automatic renewal test (nightly) [P]
  - Files: `scripts/ingress-test-renewal.sh`, `scripts/ci/nightly.sh` (call it)
  - Covers: AC-4, FR-4
  - Depends on: T4
  - Done when: the script, modelled on `scripts/pki-test-renewal.sh`, rebuilds the PKI with a 6 min leaf lifetime, polls the served `hello.lab.internal` serial/notAfter via `openssl x509 -serial -enddate`, and exits 0 only if both change before the first notAfter with no manual action; it restores the normal PKI/`.env` state afterwards (also on failure); `scripts/ci/nightly.sh` runs it; `shellcheck` clean. If the ~6 min run cannot be executed in the task's environment, the PR lists it under Not verified with the reason.

- [ ] T10 README, docs check, links
  - Files: `infra/ingress/README.md` (service/bootstrap and trust, Add a route, Reload, Bootstrap and trust, Troubleshooting, plaintext hop per route, TLS backend example, manual second-device check, forward-auth example, hello sample), `infra/hello/README.md` (short), `scripts/ingress-docs-check.sh`, `infra/coredns/README.md` and `infra/step-ca/README.md` (link to the ingress README), `scripts/ci/smoke.sh` (call the check)
  - Covers: AC-14, AC-2 (manual part), FR-12
  - Depends on: T6, T7, T8
  - Done when: `scripts/ingress-docs-check.sh` finds the headings *Add a route*, *Reload*, *Bootstrap and trust*, *Troubleshooting* in `infra/ingress/README.md` and the links from the other READMEs, and exits non-zero in a negative test with a heading removed; the README steps match the scripts as merged; `shellcheck` clean.

- [ ] T11 Image update watch [P]
  - Files: `.github/dependabot.yml` (add `/infra/ingress` and `/infra/hello`; this is not a workflow file)
  - Covers: NFR-4 (not an acceptance criterion)
  - Depends on: T3
  - Done when: `.github/dependabot.yml` lists both directories and `yamllint` passes; if digest-pinned `image:` lines are not covered by the ecosystem, the README states the manual update procedure instead.

- [ ] T12 Capability close-out
  - Files: `docs/stack.md`, `specs/003-reverse-proxy/spec.md` (Status), top-level `README.md`
  - Covers: AC-1 to AC-15 (final verification)
  - Depends on: T4–T11
  - Done when: on a fresh clone, `.env` from `.env.example` plus `scripts/ci/bootstrap.sh` (or the documented bootstrap) and `docker compose up -d --wait` pass `scripts/ingress-smoke.sh`; every AC has an automated check or a documented manual step (listed in the PR); `docs/stack.md` matches the final state; spec Status is Implemented (the `sample` to `hello` amendment is noted as handled in its separate spec PR, or listed under Not verified).

## AC coverage
| AC | Tasks |
|----|-------|
| AC-1 | T3, T4 |
| AC-2 | T3, T4, T10 (manual) |
| AC-3 | T3, T4 |
| AC-4 | T9 |
| AC-5 | T3, T4 |
| AC-6 | T6 |
| AC-7 | T2, T5, T6 |
| AC-8 | T4 |
| AC-9 | T5 |
| AC-10 | T8 |
| AC-11 | T7 |
| AC-12 | T4 |
| AC-13 | T2, T5 |
| AC-14 | T10 |
| AC-15 | T4 |
