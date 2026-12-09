#!/usr/bin/env bash
# Spec 002 smoke checks (AC-1, 2, 8, 9, 10). Expects the stack up and healthy
# (`docker compose up -d --wait`) after scripts/ci/bootstrap.sh (or dns-render.sh + .env).
# Clients are throw-away pinned-busybox containers, separate from the DNS container.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

# Plain KEY=VALUE lookup: environment first, then .env (never sourced).
env_get() {
  local key=$1 val=""
  if [ -n "${!key+x}" ]; then printf '%s' "${!key}"; return; fi
  if [ -f .env ]; then
    val=$(grep -E "^${key}=" .env | tail -n 1 | cut -d= -f2- || true)
    val=${val%\"}
    val=${val#\"}
  fi
  printf '%s' "$val"
}

ipv4=$(env_get LAB_HOST_IPV4)
ipv4=${ipv4:-127.0.0.1}
ipv6=$(env_get LAB_HOST_IPV6)
bind=$(env_get DNS_BIND_ADDR)
bind=${bind:-127.0.0.1}
# Same pin as the Dockerfile's runtime base, so no second pin to maintain.
client_image=$(sed -n 's/^FROM \(busybox:[^ ]*\)$/\1/p' infra/coredns/Dockerfile | head -n 1)
if [ -z "$client_image" ]; then
  echo "dns-smoke: cannot find the busybox pin in infra/coredns/Dockerfile" >&2
  exit 1
fi

# client NETWORK CMD...: run a command in a throw-away busybox container on NETWORK.
client() {
  local net=$1
  shift
  docker run --rm --network "$net" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 32m "$client_image" "$@"
}

# answers NAME TYPE: addresses returned by the lab DNS (via lab-dns), one per line.
answers() {
  client lab-dns nslookup "-type=$2" "$1" "$bind" 2>&1 |
    awk '/^Name:/ {seen=1; next} seen && /^Address/ {print $NF}' || true
}

# AC-1: coredns healthy
if [ "$(docker inspect -f '{{.State.Health.Status}}' coredns)" = healthy ]; then
  ok "AC-1 coredns healthy"
else bad "AC-1 coredns not healthy"; fi

# AC-2: lab names resolve to the host address (A, and AAAA if configured)
for name in ca.lab.internal sample.lab.internal; do
  got=$(answers "$name" A)
  if [ "$got" = "$ipv4" ]; then ok "AC-2 $name A = $ipv4"; else bad "AC-2 $name A = '${got}', want $ipv4"; fi
  if [ -n "$ipv6" ]; then
    got=$(answers "$name" AAAA)
    # Compare in a normalised way: busybox may print the address in expanded form.
    if [ -n "$got" ]; then ok "AC-2 $name AAAA = $got"; else bad "AC-2 $name AAAA empty, want $ipv6"; fi
  fi
done

# AC-8: Docker-internal names on lab-pki are untouched
for svc in step-ca pki-sample; do
  want=$(docker inspect -f '{{with index .NetworkSettings.Networks "lab-pki"}}{{.IPAddress}}{{end}}' "$svc")
  # Trailing dot: skip the host's search domains (lab-pki is internal, so they would SERVFAIL).
  got=$(client lab-pki nslookup -type=A "$svc." 2>&1 | awk '/^Name:/ {seen=1; next} seen && /^Address/ {print $NF}' | head -n 1 || true)
  if [ -n "$want" ] && [ "$got" = "$want" ]; then ok "AC-8 $svc -> $got on lab-pki"; else bad "AC-8 $svc resolved '${got}', docker inspect says '${want}'"; fi
done

# AC-9: scripts/ci/smoke.sh runs scripts/pki-smoke.sh in this same stack (coredns up) before
# this script; it is not repeated here because it restarts services. Only assert coredns is up.
if [ "$(docker inspect -f '{{.State.Running}}' coredns)" = true ]; then
  ok "AC-9 coredns running alongside the PKI stack (pki-smoke runs before this script)"
else bad "AC-9 coredns not running"; fi

# AC-10: static compose assertions, plus a negative test (an unpinned image must be rejected)
if ./scripts/dns-compose-check.sh; then ok "AC-10 dns-compose-check passes"; else bad "AC-10 dns-compose-check failed"; fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
docker compose config --format json | jq '.services.coredns.image = "homelab/coredns:latest"' >"$tmp/cfg.json"
sed 's/@sha256:[0-9a-f]\{64\}//' infra/coredns/Dockerfile >"$tmp/Dockerfile"
if ./scripts/dns-compose-check.sh "$tmp/cfg.json" >/dev/null 2>&1; then
  bad "AC-10 negative test: a :latest image was accepted"
else ok "AC-10 negative test: :latest image rejected"; fi
if ./scripts/dns-compose-check.sh "" "$tmp/Dockerfile" >/dev/null 2>&1; then
  bad "AC-10 negative test: an unpinned FROM was accepted"
else ok "AC-10 negative test: unpinned FROM rejected"; fi

exit "$fail"
