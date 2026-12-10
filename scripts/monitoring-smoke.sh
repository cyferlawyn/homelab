#!/usr/bin/env bash
# Spec 004 smoke checks (AC-1, 2, 3, 7, 8, 10, 11, 12, 14). Expects the stack up after
# scripts/ci/bootstrap.sh (`docker compose up -d --wait`) and the spec 002/003 DNS and ingress.
# Clients are throw-away containers on lab-dns that use the lab DNS (--dns $DNS_BIND_ADDR), have the
# lab root mounted read-only and never use -k. Certificate details are read with the host's openssl.
# At the end it restarts the stack (down/up, no -v) for the persistence check (AC-14).
#
# Pinned client image (same as scripts/ingress-smoke.sh, spec 003 T6):
#   curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

client_image=curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
root=$PWD/pki/certs/root_ca.crt
prom=https://prometheus.lab.internal
services="prometheus alertmanager mailpit mon-tls node-exporter telegraf blackbox"

fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

# Plain KEY=VALUE lookup: environment first, then .env (never sourced).
env_get() {
  local key=$1 val=""
  if [ -n "${!key+x}" ]; then
    printf '%s' "${!key}"
    return
  fi
  if [ -f .env ]; then
    val=$(grep -E "^${key}=" .env | tail -n 1 | cut -d= -f2- || true)
    val=${val%\"}
    val=${val#\"}
  fi
  printf '%s' "$val"
}

dns=$(env_get DNS_BIND_ADDR)
dns=${dns:-127.0.0.1}
bind=$(env_get INGRESS_BIND_ADDR)
bind=${bind:-127.0.0.1}
retention=$(env_get METRICS_RETENTION_DAYS)
retention=${retention:-15}

if [ "$bind" = 127.0.0.1 ] || [ "$dns" = 127.0.0.1 ]; then
  echo "monitoring-smoke: INGRESS_BIND_ADDR and DNS_BIND_ADDR must be the host's LAN address (not loopback) so containers can reach them" >&2
  exit 1
fi

# curl_client CACERT ARGS...: curl in a throw-away container on lab-dns, resolving via the lab DNS.
curl_client() {
  local cacert=$1
  shift
  docker run --rm --network lab-dns --dns "$dns" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 64m \
    -v "$cacert:/ca/root_ca.crt:ro" "$client_image" --cacert /ca/root_ca.crt "$@"
}

docker pull -q "$client_image" >/dev/null

# query EXPR: instant query through the ingress, prints the number of result samples.
query_count() {
  curl_client "$root" -sS --fail --max-time 20 -G --data-urlencode "query=$1" "$prom/api/v1/query" 2>/dev/null |
    jq -r '.data.result | length' 2>/dev/null || echo 0
}

# expect_samples LABEL EXPR: at least one sample, polled for up to 120 s (first scrapes).
expect_samples() {
  local label=$1 expr=$2 n=0
  for _ in $(seq 1 24); do
    n=$(query_count "$expr")
    if [ "${n:-0}" -ge 1 ] 2>/dev/null; then
      ok "$label: $expr -> $n sample(s)"
      return 0
    fi
    sleep 5
  done
  bad "$label: $expr returned no sample"
}

wait_healthy() {
  local c=$1 s=""
  for _ in $(seq 1 60); do
    s=$(docker inspect -f '{{.State.Health.Status}}' "$c" 2>/dev/null || true)
    [ "$s" = healthy ] && return 0
    sleep 2
  done
  return 1
}

# AC-1: all seven services healthy
for c in $services; do
  if wait_healthy "$c"; then ok "AC-1 $c healthy"; else bad "AC-1 $c not healthy"; fi
done

# AC-2: host and container metrics through the ingress, verified against the lab root (no -k)
expect_samples "AC-2" 'node_memory_MemAvailable_bytes'
expect_samples "AC-2" 'docker_container_cpu_usage_percent{com_docker_compose_service="prometheus"}'

# AC-3: CA metric and certificate expiry for the CA and the sample endpoints
expect_samples "AC-3" 'probe_success{job="ca"}'
for n in ca.lab.internal hello.lab.internal sample.lab.internal; do
  expect_samples "AC-3" "probe_ssl_earliest_cert_expiry{instance=~\"https://$n.*\"}"
done

# AC-11: every *.mon.lab.internal scrape verifies against the lab root and is up
for j in alertmanager mailpit node-exporter telegraf blackbox; do
  expect_samples "AC-11" "up{job=\"$j\"} == 1"
done

# AC-11: a wrong trust anchor makes the check fail (the verification is real)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/k.pem" -out "$tmp/wrong.crt" -subj "/CN=wrong-root" -days 1 >/dev/null 2>&1
chmod 644 "$tmp/wrong.crt"
if curl_client "$tmp/wrong.crt" -sS --fail --max-time 20 -o /dev/null "$prom/-/healthy" >/dev/null 2>&1; then
  bad "AC-11 a wrong --cacert was accepted"
else ok "AC-11 a wrong --cacert is rejected"; fi

# days_form N: Prometheus reports a duration in its canonical form (7d is shown as 1w, 15d stays 15d).
days_form() {
  if [ $(($1 % 7)) -eq 0 ]; then printf '%sw' $(($1 / 7)); else printf '%sd' "$1"; fi
}

# AC-7, AC-8: retention flags as reported by Prometheus
flag() {
  curl_client "$root" -sS --fail --max-time 20 "$prom/api/v1/status/flags" 2>/dev/null | jq -r --arg k "$1" '.data[$k] // ""' 2>/dev/null || true
}
t=$(flag storage.tsdb.retention.time)
s=$(flag storage.tsdb.retention.size)
if [ "$t" = "${retention}d" ] || [ "$t" = "$(days_form "$retention")" ]; then ok "AC-7 retention.time=$t (${retention}d)"; else bad "AC-7 retention.time='$t', want ${retention}d"; fi
# The flag is configured as 10GB; Prometheus prints its binary-unit form (10GiB).
if [ "$s" = 10GB ] || [ "$s" = 10GiB ]; then ok "AC-8 retention.size=$s (configured 10GB)"; else bad "AC-8 retention.size='$s', want 10GB"; fi

# AC-7: the single knob takes effect (7d), then restore the configured value
METRICS_RETENTION_DAYS=7 docker compose up -d --wait --wait-timeout 120 prometheus >/dev/null 2>&1 || true
wait_healthy prometheus || true
t=""
for _ in $(seq 1 15); do
  t=$(flag storage.tsdb.retention.time)
  { [ "$t" = 7d ] || [ "$t" = 1w ]; } && break
  sleep 2
done
if [ "$t" = 7d ] || [ "$t" = 1w ]; then ok "AC-7 METRICS_RETENTION_DAYS=7 -> retention.time=7d"; else bad "AC-7 with METRICS_RETENTION_DAYS=7 retention.time='$t'"; fi
docker compose up -d --wait --wait-timeout 120 prometheus >/dev/null 2>&1 || bad "restoring prometheus failed"
wait_healthy prometheus || bad "prometheus not healthy after restore"

# AC-10: monitoring networks are internal; the Prometheus container has no internet egress
for nw in lab-mon lab-pki lab-backend; do
  if [ "$(docker network inspect -f '{{.Internal}}' "$nw" 2>/dev/null || true)" = true ]; then ok "AC-10 network $nw is internal"
  else bad "AC-10 network $nw is not internal"; fi
done
if docker exec prometheus wget -T3 -q -O- http://example.com >/dev/null 2>&1; then
  bad "AC-10 prometheus reached http://example.com"
else ok "AC-10 prometheus has no internet egress"; fi

# AC-12: certificates presented to the LAN chain to the lab root
for n in prometheus alertmanager mailpit; do
  out=$(echo | openssl s_client -connect "$bind:443" -servername "$n.lab.internal" -CAfile "$root" \
    -verify_return_error -verify_hostname "$n.lab.internal" 2>&1 || true)
  if printf '%s' "$out" | grep -q 'Verify return code: 0 (ok)'; then ok "AC-12 $n.lab.internal verifies against the lab root"
  else bad "AC-12 $n.lab.internal: $(printf '%s' "$out" | grep -E 'Verify|error' | tr '\n' ' ')"; fi
done

# AC-14: a stored sample survives down/up (no -v)
for _ in $(seq 1 12); do
  [ "$(query_count 'up{job="prometheus"}')" -ge 1 ] 2>/dev/null && break
  sleep 5
done
t0=$(date +%s)
sleep 20
docker compose down >/dev/null 2>&1 || bad "AC-14 docker compose down failed"
if docker compose up -d --wait --wait-timeout 180 >/dev/null 2>&1; then
  n=0
  for _ in $(seq 1 12); do
    n=$(curl_client "$root" -sS --fail --max-time 20 -G --data-urlencode 'query=up{job="prometheus"}' \
      --data-urlencode "start=$((t0 - 15))" --data-urlencode "end=$t0" --data-urlencode step=5 \
      "$prom/api/v1/query_range" 2>/dev/null | jq -r '[.data.result[].values | length] | add // 0' 2>/dev/null || echo 0)
    [ "${n:-0}" -ge 1 ] 2>/dev/null && break
    sleep 5
  done
  if [ "${n:-0}" -ge 1 ] 2>/dev/null; then ok "AC-14 $n sample(s) from before the restart are queryable"
  else bad "AC-14 no samples from before the restart"; fi
else
  bad "AC-14 the stack did not come back healthy after down/up"
fi

exit "$fail"
