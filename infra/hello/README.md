# hello (sample backend)

Spec: [003](../../specs/003-reverse-proxy/spec.md) · Served by the [ingress](../ingress/README.md) as `hello.lab.internal`.

A Caddy container (same digest-pinned image as the ingress) answering plain HTTP on the internal
`lab-backend` network only; it publishes no host port.

- `:8080` returns `hello from the lab ingress` (route file `ingress.caddy`).
- `:8081` is a forward-auth stub that always answers 401 (route `auth-demo.ingress.caddy`,
  `auth-demo.lab.internal`); real enforcement belongs to the SSO spec.
- Healthcheck: `wget` on `:8080`; restart `unless-stopped`; `json-file` logs (10 MiB x 3); read-only
  root FS, `cap_drop: ALL`, `no-new-privileges`, 64 MiB, pids limit.
