#!/usr/bin/env bash
# Spec 005 AC-15: the name resolves through the lab DNS and works from an internal-only network (no internet).
# shellcheck source=scripts/logs-smoke.d/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

offline_net=logs-smoke-offline
extra_cleanup+=("docker network disconnect $offline_net ingress" "docker network rm $offline_net")

resolved=$(docker run --rm --network lab-dns --read-only --cap-drop ALL "$busybox_image" nslookup "$name" "$dns" 2>/dev/null | awk '/^Address/ {a=$NF} END {print a}')
if [ -n "$host_ip" ] && [ "$resolved" = "$host_ip" ]; then ok "AC-15 $name resolves to LAB_HOST_IPV4 ($host_ip) via the lab DNS"; else bad "AC-15 $name resolved to '$resolved', expected '$host_ip'"; fi

docker network rm "$offline_net" >/dev/null 2>&1 || true
docker network create --internal "$offline_net" >/dev/null
docker network connect --alias "$name" "$offline_net" ingress
code=$(docker run --rm --network "$offline_net" --read-only --cap-drop ALL --security-opt no-new-privileges:true \
  -v "$root:/ca/root_ca.crt:ro" -v "$tmp/netrc:/n/netrc:ro" "$client_image" \
  --cacert /ca/root_ca.crt --netrc-file /n/netrc -sS --max-time 20 -o /dev/null -w '%{http_code}' "https://$name/select/vmui/" 2>/dev/null || true)
if [ "$code" = 200 ]; then ok "AC-15 query works from an internal-only network (no internet)"; else bad "AC-15 internal-only client got '$code'"; fi

finish
