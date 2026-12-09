# ingress (TLS reverse proxy for `*.lab.internal`)

Spec: [003](../../specs/003-reverse-proxy/spec.md) · Plan: [plan.md](../../specs/003-reverse-proxy/plan.md) · ADR: [0003](../../docs/adr/0003-ingress-caddy.md)

## Service

One Caddy container (`ingress`, `caddy:2.11.9-alpine` pinned by digest) is the only LAN-facing web
component. It publishes `80` and `443` on `INGRESS_BIND_ADDR` only (never a wildcard), obtains a
certificate per route name from step-ca over ACME http-01, redirects HTTP to HTTPS and proxies to
backends over the internal `lab-backend` network.

- Networks: `lab-pki` (internal; ACME and http-01 validation, one alias per route name), `lab-edge`
  (lets Docker publish the ports), `lab-backend` (internal; the only path to backends).
- Persistence: the `ingress-data` volume keeps the ACME account and certificates, so a restart does
  not re-issue. Losing it only means re-issuance.
- Healthcheck: admin API answers **and** a lab certificate exists, so `healthy` means the CA issued one.
- Hardening: read-only root FS, `cap_drop: ALL` plus `NET_BIND_SERVICE`, `no-new-privileges`,
  128 MiB, pids limit; restart `unless-stopped`; `json-file` logs (10 MiB x 3):
  `docker compose logs ingress` shows the JSON access log.
- Renewal is automatic (Caddy renews when about a third of the lifetime remains); the nightly
  `scripts/ingress-test-renewal.sh` proves it.
- The `infra/ingress/Caddyfile` holds only global options, the HTTP redirect and the `import` of the
  rendered routes. It does not change when a route is added.

The `hello` sample backend (`infra/hello/`, see its [README](../hello/README.md)) is served as
`hello.lab.internal`.

## Bootstrap and trust

1. Bring up the PKI and DNS first ([step-ca](../step-ca/README.md#bootstrap),
   [coredns](../coredns/README.md#bootstrap)).
2. In `.env` set `INGRESS_BIND_ADDR` to the lab host's LAN IP. It should equal `LAB_HOST_IPV4`
   (the address DNS answers with); `scripts/ingress-render.sh` warns if they differ. The default
   `127.0.0.1` only serves the host itself.
3. `scripts/ingress-render.sh` (renders the routes and the `lab-pki` alias file the top-level
   `compose.yaml` includes), then `scripts/dns-render.sh`.
4. `docker compose up -d --wait`.
5. Check: `curl --cacert pki/certs/root_ca.crt https://hello.lab.internal` returns the hello body.

Clients must trust the lab root: see [Trust the lab root](../step-ca/README.md#trust-the-lab-root).
Clients must also resolve the names through the lab DNS ([coredns](../coredns/README.md)).

**Manual second-device check (AC-2):** on a LAN device that uses the lab DNS and has the root
installed, open `https://hello.lab.internal` in a browser: it loads without a certificate warning.

**Plaintext hop:** ingress to backend is plain HTTP on the internal, egress-less `lab-backend`
network (accepted, NFR-2). Each route file says so in its comment. A backend that speaks TLS can be
proxied with verification:

```
myapp.lab.internal {
	import lab_tls
	reverse_proxy https://myapp:8443 {
		transport http {
			tls_trust_pool file /pki/root_ca.crt
		}
	}
}
```

## Add a route

1. Add the name (`<name>.lab.internal`) to `infra/coredns/records.txt` and run `scripts/dns-render.sh`.
2. Put a route file next to the service, `infra/<service>/ingress.caddy` (or
   `infra/<service>/<variant>.ingress.caddy`), with exactly one site block:
   ```
   myapp.lab.internal {
   	import lab_tls
   	reverse_proxy myapp:8080
   }
   ```
3. Attach the backend to `lab-backend` in its compose file (no published ports).
4. Run `scripts/ingress-reload.sh` (see *Reload*), then
   `curl --cacert pki/certs/root_ca.crt https://myapp.lab.internal`.

`scripts/ingress-render.sh` rejects a site address outside `*.lab.internal`, a wildcard site, several
addresses in one block, and a name missing from `records.txt`.

### Forward-auth example
`infra/hello/auth-demo.ingress.caddy` delegates authorisation with Caddy's `forward_auth` to a stub
that always answers 401 (`https://auth-demo.lab.internal` returns 401, `hello.lab.internal` stays 200).
It only shows readiness; real enforcement belongs to the SSO spec.

## Reload

`scripts/ingress-reload.sh` renders the routes, hot-attaches new `lab-pki` aliases to the running
ingress (`docker network disconnect/connect --alias lab-pki`, which leaves the published ports
alone) and runs `caddy reload` (graceful, no dropped requests, no other container restarted). It is
idempotent. If the ingress is not running it only renders; `docker compose up -d` then applies it.

## Troubleshooting
- **`ingress` unhealthy / no certificate:** `docker compose logs ingress step-ca`. The route name
  must be in `records.txt` and rendered, and the alias must exist on `lab-pki`
  (`docker inspect ingress`); run `scripts/ingress-reload.sh`.
- **Compose cannot find the aliases file:** run `scripts/ingress-render.sh` before `docker compose`.
- **Bind error on 80/443:** `INGRESS_BIND_ADDR` must be an address of this host and the ports free
  (`ss -lnt 'sport = :443'`).
- **Certificate warning on a client:** the lab root is not installed there (see *Bootstrap and trust*).
- **Name does not resolve:** see the [coredns troubleshooting](../coredns/README.md#troubleshooting).
- **Unknown name:** `https://<unknown>.lab.internal` fails the TLS handshake by design, and plain HTTP
  to it is redirected to HTTPS; it never serves another route.
- **Update the image:** bump the tag and digest in `infra/ingress/compose.yaml` and
  `infra/hello/compose.yaml` together, then `docker compose up -d`. Dependabot watches
  `/infra/ingress` and `/infra/hello` (`docker-compose` ecosystem); if it skips the digest-pinned
  line, update it by hand.
