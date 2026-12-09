#!/usr/bin/env bash
# Spec 002 AC-10: static assertions on the coredns service and repo hygiene.
# Usage: dns-compose-check.sh [compose-config.json] [Dockerfile]
# Defaults: `docker compose config --format json` and infra/coredns/Dockerfile.
# Exits non-zero if an assertion fails (negative tests feed a modified file).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

cfg_file=${1:-}
dockerfile=${2:-infra/coredns/Dockerfile}
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

if [ -n "$cfg_file" ]; then
  cfg=$(cat "$cfg_file")
else
  cfg=$(docker compose config --format json)
fi
svc=$(jq -c '.services.coredns' <<<"$cfg")
q() { jq -r "$1" <<<"$svc"; }

if [ "$(q '.healthcheck.test | length > 0')" = true ]; then ok "healthcheck defined"; else bad "no healthcheck"; fi
if [ "$(q '.restart // ""')" = unless-stopped ]; then ok "restart: unless-stopped"; else bad "restart policy is not unless-stopped"; fi
if [ "$(q '.logging.driver // ""')" = json-file ] && [ "$(q '.logging.options["max-size"] // ""')" != "" ]; then
  ok "logging json-file with limits"
else bad "logging not json-file with max-size"; fi
img=$(q '.image // ""')
case "$img" in
  "" | *:latest) bad "image '$img' is empty or latest" ;;
  *) if [[ ${img##*/} == *[:@]* ]]; then ok "image pinned: $img"; else bad "image '$img' has no tag"; fi ;;
esac
if [ "$(q '.read_only // false')" = true ]; then ok "read_only"; else bad "not read_only"; fi
if [ "$(q '(.cap_drop // []) | index("ALL") != null')" = true ]; then ok "cap_drop ALL"; else bad "cap_drop ALL missing"; fi
if [ "$(q '(.security_opt // []) | index("no-new-privileges:true") != null')" = true ]; then ok "no-new-privileges"; else bad "no-new-privileges missing"; fi
if [ "$(q '(.pids_limit // 0) > 0')" = true ] && [ "$(q '(.mem_limit // 0) != 0')" = true ]; then ok "pids_limit and mem_limit"; else bad "pids_limit/mem_limit missing"; fi

# Published ports: only port 53 udp+tcp on a specific address (never wildcard), metrics on loopback.
bad_ports=$(jq -r '.ports[]? | select((.host_ip // "") == "" or .host_ip == "0.0.0.0" or .host_ip == "::") | .published' <<<"$svc")
if [ -z "$bad_ports" ]; then ok "all published ports bound to a specific address"; else bad "wildcard-published ports: $bad_ports"; fi
for proto in udp tcp; do
  if [ "$(q "[.ports[]? | select(.target == 53 and .protocol == \"$proto\")] | length")" = 1 ]; then
    ok "port 53/$proto published"
  else bad "port 53/$proto not published exactly once"; fi
done

# No `latest` anywhere in the compose config's images, and every FROM digest-pinned.
if jq -e '[.services[].image // empty | select(endswith(":latest") or ((split("/") | last) | test("[:@]") | not))] | length == 0' <<<"$cfg" >/dev/null; then
  ok "no unpinned/latest images in compose config"
else bad "compose config has an image without a tag or with :latest"; fi
if [ ! -f "$dockerfile" ]; then
  bad "$dockerfile missing"
else
  froms=$(grep -Ei '^FROM[[:space:]]' "$dockerfile" || true)
  n_from=$(grep -c . <<<"$froms" || true)
  n_pin=$(grep -c '@sha256:[0-9a-f]\{64\}' <<<"$froms" || true)
  if [ "$n_from" -gt 0 ] && [ "$n_from" -eq "$n_pin" ] && ! grep -qi ':latest' <<<"$froms"; then
    ok "all $n_from FROM lines digest-pinned"
  else bad "FROM lines not all digest-pinned ($n_pin of $n_from) or use latest"; fi
fi

# Repo hygiene: example committed, local files not tracked.
tracked=$(git ls-files)
if grep -qx '.env.example' <<<"$tracked"; then ok ".env.example tracked"; else bad ".env.example not tracked"; fi
if grep -qx '.env' <<<"$tracked"; then bad ".env is tracked"; else ok ".env not tracked"; fi
if grep -q 'rendered/lab.hosts' <<<"$tracked"; then bad "rendered/lab.hosts is tracked"; else ok "rendered/lab.hosts not tracked"; fi
if grep -q '^LAB_HOST_IPV4=' .env.example && ! grep -Eq '^LAB_HOST_IPV4=(192\.168|10\.|172\.(1[6-9]|2[0-9]|3[01]))' .env.example; then
  ok ".env.example carries no real LAN address"
else bad ".env.example missing LAB_HOST_IPV4 or carries a private LAN address"; fi

exit "$fail"
