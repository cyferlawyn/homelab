# ingress – TLS reverse proxy for `*.lab.internal` (spec 003)

Caddy (`caddy:2.11.9-alpine`, pinned by tag and digest, see ADR [0003](../../docs/adr/0003-ingress-caddy.md))
is the single HTTPS entry point of the lab. Every service is reachable as `https://<name>.lab.internal`
on ports 80/443 with a per-name certificate that Caddy obtains from step-ca over ACME (http-01) and
renews on its own. Plain HTTP is redirected to HTTPS. Names resolve through the lab DNS
([`infra/coredns`](../coredns/README.md)).

- **Ports:** 80 and 443 are published on `INGRESS_BIND_ADDR` only (the LAN IP, never `0.0.0.0`).
- **Networks:** `lab-edge` (published ports), `lab-pki` (internal; reaches step-ca and receives the
  ACME validation, one alias per route name), `lab-backend` (internal; reaches the backends).
- **Healthcheck:** admin API answers and at least one certificate from the lab CA is in the
  `ingress-data` volume. Logs: `docker compose logs ingress` (JSON access log, json-file, rotated).
- **Routes live next to their service**, in `infra/<service>/ingress.caddy`. The tracked
  `Caddyfile` holds only global options, the HTTP redirect and an `import` line and never changes
  when a route is added.
- **Sample backend:** `hello.lab.internal` ([`infra/hello`](../hello/README.md)).

## Bootstrap and trust
1. `cp .env.example .env` and set `LAB_HOST_IPV4` and `INGRESS_BIND_ADDR` to the LAN IP of the lab
   host (the same value; `scripts/ingress-render.sh` warns if they differ). Bring up the PKI and DNS
   first, see [`infra/step-ca/README.md`](../step-ca/README.md) and [`infra/coredns/README.md`](../coredns/README.md).
2. `scripts/ingress-render.sh` (writes the git-ignored `rendered/` directory and sets
   `INGRESS_ALIASES_FILE` in `.env`).
3. `docker compose up -d --wait`
4. Clients must use the lab DNS and trust the **root** certificate
   ([Trust the lab root](../step-ca/README.md#trust-the-lab-root)). Check on the host:

```sh
curl --cacert pki/certs/root_ca.crt https://hello.lab.internal
curl -sI http://hello.lab.internal        # 3xx to https://hello.lab.internal/
```

Second LAN device (manual check, AC-2): point its DNS at the lab host, install the root as described
in the step-ca README (or pass `--cacert root_ca.crt`) and run the first command above from there.
It must return `hello from the lab ingress` with HTTP 200. Never use `-k`.

## Add a route
1. Add the name to `infra/coredns/records.txt` and run `scripts/dns-render.sh`.
2. Create `infra/<service>/ingress.caddy` (a second route for the same service:
   `infra/<service>/<variant>.ingress.caddy`) with exactly one site block for a `*.lab.internal`
   name. Always `import lab_tls`; without it Caddy would issue from its own local CA instead of step-ca.

```caddy
whoami.lab.internal {
	import lab_tls
	reverse_proxy whoami:80
}
```

3. Make sure the backend joins the `lab-backend` network.
4. `scripts/ingress-reload.sh` (see Reload). Only the ingress is touched; other routes keep serving.
5. `curl --cacert pki/certs/root_ca.crt https://whoami.lab.internal`

`scripts/ingress-render.sh` rejects a site address outside `*.lab.internal`, a wildcard, several
addresses in one block and names missing from `records.txt`.

**Plaintext hop:** the connection ingress → backend is plain HTTP on the internal `lab-backend`
network (no egress, no published ports). This is an accepted decision for backends without TLS;
state it in the route file comment. A backend with TLS uses:

```caddy
secure.lab.internal {
	import lab_tls
	reverse_proxy https://secure:8443 {
		transport http {
			tls_trusted_ca_certs /pki/root_ca.crt
		}
	}
}
```

**Forward auth:** `infra/hello/auth-demo.ingress.caddy` shows the pattern: `forward_auth <auth-service>`
before `reverse_proxy`. The stub there always answers 401. No route enforces authentication by
default; the real identity-aware service belongs to the SSO spec.

## Reload
```sh
scripts/ingress-reload.sh
```
Renders the route files, hot-attaches new `lab-pki` aliases to the running container
(`docker network disconnect/connect --alias`; published ports are kept) and runs `caddy reload`. It is
idempotent, needs no container restart and drops no requests on existing routes. If the ingress is
not running it only renders; `docker compose up -d` then applies the aliases. A changed `Caddyfile`
or compose file still needs `docker compose up -d ingress`.

## Troubleshooting
- **Certificate error / unknown CA:** the client does not trust `pki/certs/root_ca.crt`. Check the
  chain: `openssl s_client -connect <name>.lab.internal:443 -servername <name>.lab.internal -CAfile pki/certs/root_ca.crt`.
- **Issuer is "Caddy Local Authority":** the route lacks `import lab_tls`.
- **Ingress unhealthy / no certificate:** `docker compose logs ingress step-ca`. The name needs a
  `lab-pki` alias (run `scripts/ingress-reload.sh`) and a record in `records.txt`.
- **Name does not resolve:** `nslookup <name> <lab-ip>`; see the DNS README.
- **Unknown host:** the TLS handshake fails and plain HTTP is redirected; this is intended.
- **Connection refused from another device:** `INGRESS_BIND_ADDR` must be the LAN IP, not `127.0.0.1`.
- **Checks:** `scripts/ingress-smoke.sh` (TLS, redirect, reload, offline, forward-auth),
  `scripts/ingress-compose-check.sh`, `scripts/ingress-docs-check.sh`; renewal:
  `scripts/ingress-test-renewal.sh` (nightly, about 6 minutes).
