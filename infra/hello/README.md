# hello – sample backend for the ingress (spec 003)

A second pinned Caddy container that answers `hello from the lab ingress` on `:8080` and serves as
the example route `hello.lab.internal` (`ingress.caddy`). It is on the internal `lab-backend`
network only, publishes no host port and speaks plain HTTP to the ingress (accepted hop, see the
[ingress README](../ingress/README.md)). Healthcheck: `wget` against `127.0.0.1:8080`; logs:
`docker compose logs hello`.

`:8081` is a forward-auth stub that always answers 401, used by `auth-demo.ingress.caddy`
(`auth-demo.lab.internal`) to show that the ingress can delegate authorisation. It is a demo, not
an authentication service.

Copy `ingress.caddy` as a starting point for a new route; see "Add a route" in the ingress README.
