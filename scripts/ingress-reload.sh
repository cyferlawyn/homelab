#!/usr/bin/env bash
# Apply route changes to the running ingress without restarting anything (spec 003, AC-6/AC-7, FR-7).
#
#   1. scripts/ingress-render.sh        (route files -> rendered/routes.d + rendered/compose.aliases.yaml)
#   2. hot-attach the lab-pki aliases   (docker network disconnect/connect --alias lab-pki ingress; only
#                                        the CA-facing attachment is touched, published ports stay)
#   3. caddy reload                     (graceful: in-flight and new requests keep being served)
#
# Idempotent: the network step is skipped when the aliases already match, and a reload with an
# unchanged configuration is a no-op. If the ingress is not running only the render step runs; the
# next `docker compose up -d` picks the aliases up from the rendered file.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

container=ingress
network=lab-pki
aliases_file=infra/ingress/rendered/compose.aliases.yaml

./scripts/ingress-render.sh

if [ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null || true)" != true ]; then
  echo "ingress-reload: $container is not running; rendered only (docker compose up -d applies it)"
  exit 0
fi

# Desired aliases: the route names from the rendered file plus the compose service name.
desired=$(sed -n 's/^ *- \(.*\)$/\1/p' "$aliases_file" | sort -u)
desired=$(printf '%s\n%s\n' "$desired" "$container" | sort -u | sed '/^$/d')

# Current aliases on lab-pki, without Docker's automatic container-id alias.
short_id=$(docker inspect -f '{{printf "%.12s" .Id}}' "$container")
current=$(docker inspect -f "{{range (index .NetworkSettings.Networks \"$network\").Aliases}}{{println .}}{{end}}" "$container" |
  sort -u | sed '/^$/d' | grep -vx "$short_id" || true)

if [ "$desired" != "$current" ]; then
  args=()
  while IFS= read -r a; do
    args+=(--alias "$a")
  done <<<"$desired"
  docker network disconnect "$network" "$container"
  docker network connect "${args[@]}" "$network" "$container"
  echo "ingress-reload: lab-pki aliases updated: $(echo "$desired" | tr '\n' ' ')"
else
  echo "ingress-reload: lab-pki aliases already up to date"
fi

docker exec "$container" caddy reload --config /etc/caddy/Caddyfile
echo "ingress-reload: caddy reloaded"
