#!/usr/bin/env bash
# Spec 003 AC-9, AC-13, NFR-1, NFR-3, NFR-4: static assertions on the ingress and hello services,
# the published ports, the ingress Caddyfile and repo hygiene.
# Usage: ingress-compose-check.sh [compose-config.json] [Caddyfile]
# Defaults: `docker compose config --format json` and infra/ingress/Caddyfile.
# Exits non-zero if an assertion fails (negative tests feed a modified file).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

cfg_file=${1:-}
caddyfile=${2:-infra/ingress/Caddyfile}
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

if [ -n "$cfg_file" ]; then
  cfg=$(cat "$cfg_file")
else
  cfg=$(docker compose config --format json)
fi

# --- Per-service hygiene (AC-13, NFR-4) for ingress and hello ---
for name in ingress hello; do
  svc=$(jq -c --arg n "$name" '.services[$n] // empty' <<<"$cfg")
  if [ -z "$svc" ]; then
    bad "$name: service missing from compose config"
    continue
  fi
  q() { jq -r "$1" <<<"$svc"; }
  if [ "$(q '(.healthcheck.test // []) | length > 0')" = true ]; then ok "$name: healthcheck defined"; else bad "$name: no healthcheck"; fi
  if [ "$(q '.restart // ""')" = unless-stopped ]; then ok "$name: restart unless-stopped"; else bad "$name: restart policy is not unless-stopped"; fi
  if [ "$(q '.logging.driver // ""')" = json-file ] && [ "$(q '.logging.options["max-size"] // ""')" != "" ]; then
    ok "$name: logging json-file with limits"
  else bad "$name: logging not json-file with max-size"; fi
  img=$(q '.image // ""')
  if [ -z "$img" ] || [[ $img == *:latest* ]]; then
    bad "$name: image '$img' is empty or latest"
  elif [[ $img =~ :[^/@]+@sha256:[0-9a-f]{64}$ ]]; then
    ok "$name: image pinned by tag and digest"
  else
    bad "$name: image '$img' is not pinned by tag and @sha256 digest"
  fi
done

# No image anywhere without a tag/digest, and none using latest (NFR-4).
if jq -e '[.services[].image // empty | select(test(":latest($|@)") or ((split("/") | last) | test("[:@]") | not))] | length == 0' <<<"$cfg" >/dev/null; then
  ok "no unpinned/latest images in compose config"
else bad "compose config has an image without a tag or with :latest"; fi

# --- Published ports (AC-9, NFR-1) ---
others=$(jq -r '[.services | to_entries[] | select((.value.ports // []) | length > 0) | .key] | map(select(. != "ingress" and . != "coredns" and . != "pki-sample")) | join(" ")' <<<"$cfg")
if [ -z "$others" ]; then ok "only ingress, coredns, pki-sample publish ports"; else bad "unexpected services with published ports: $others"; fi

want_addr=${INGRESS_BIND_ADDR:-}
if [ -z "$want_addr" ] && [ -f .env ]; then
  want_addr=$(sed -n 's/^INGRESS_BIND_ADDR=//p' .env | tail -n 1)
fi
want_addr=${want_addr:-127.0.0.1}
ing_ports=$(jq -c '[.services.ingress.ports[]? | {t: .target, h: (.host_ip // ""), p: (.published | tostring)}] | sort_by(.t)' <<<"$cfg")
if jq -e --arg a "$want_addr" 'length == 2 and .[0].t == 80 and .[0].p == "80" and .[1].t == 443 and .[1].p == "443" and all(.[]; .h == $a and .h != "" and .h != "0.0.0.0" and .h != "::")' <<<"$ing_ports" >/dev/null; then
  ok "ingress publishes only 80 and 443, on $want_addr"
else bad "ingress ports are not exactly 80 and 443 on $want_addr: $ing_ports"; fi

# Runtime view, where checkable (only when the ingress container is running).
if [ -z "$cfg_file" ] && [ "$(docker inspect -f '{{.State.Running}}' ingress 2>/dev/null || true)" = true ]; then
  dp=$(docker port ingress 2>/dev/null || true)
  if [ -n "$dp" ] && ! grep -Eq '(^|-> )(0\.0\.0\.0|\[::\]):' <<<"$dp" && [ "$(grep -c -e "-> $want_addr:" <<<"$dp")" -ge 2 ]; then
    ok "docker port ingress: only $want_addr"
  else bad "docker port ingress shows a wildcard or unexpected binding: $dp"; fi
  if command -v ss >/dev/null 2>&1; then
    wild=$(ss -lnt 2>/dev/null | awk '$4 ~ /^(0\.0\.0\.0|\[::\]|\*):(80|443)$/ {print $4}' || true)
    if [ -z "$wild" ]; then ok "ss: no wildcard listener on 80/443"; else bad "ss: wildcard listener(s): $wild"; fi
  fi
else
  echo "skip runtime port checks (ingress not running or a config file was given)"
fi

# --- Caddyfile: only global options, the HTTP redirect and the import (AC-7) ---
if [ ! -f "$caddyfile" ]; then
  bad "$caddyfile missing"
else
  # Top-level (unindented) lines that are not comments, closers, the global block, the redirect site or the import.
  stray=$(grep -Ev '^([[:space:]]|#|$|\{$|\}$|http:// \{$|import /etc/caddy/routes\.d/\*\.caddy$)' "$caddyfile" || true)
  if [ -z "$stray" ]; then ok "Caddyfile top level: only global options, HTTP redirect, import"; else bad "Caddyfile has other top-level content: $stray"; fi
  if grep -qx 'import /etc/caddy/routes.d/\*.caddy' "$caddyfile"; then ok "Caddyfile imports routes.d"; else bad "Caddyfile lacks the routes.d import"; fi
  if grep -Eq 'reverse_proxy|[a-z0-9-]+\.lab\.internal' "$caddyfile"; then bad "Caddyfile contains a route"; else ok "Caddyfile contains no route"; fi
fi

# --- Repo hygiene (AC-13): host input only as *.example ---
tracked=$(git ls-files)
if grep -qx '.env.example' <<<"$tracked"; then ok ".env.example tracked"; else bad ".env.example not tracked"; fi
if grep -Eq '(^|/)\.env($|\.)' <<<"$(grep -v '\.example$' <<<"$tracked")"; then bad "a non-example .env file is tracked"; else ok "no .env tracked (only *.example)"; fi
if grep -q '^infra/ingress/rendered/' <<<"$tracked"; then bad "infra/ingress/rendered is tracked"; else ok "rendered ingress files not tracked"; fi

exit "$fail"
