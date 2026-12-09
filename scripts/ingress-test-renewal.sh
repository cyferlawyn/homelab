#!/usr/bin/env bash
# Spec 003 / T9 (AC-4, FR-4): the ingress renews its ACME certificate unattended. Slow (~6 min);
# run by scripts/ci/nightly.sh. Modelled on scripts/pki-test-renewal.sh. DESTRUCTIVE for local
# state: it tears the stack down with its volumes and recreates the PKI with a 6m leaf lifetime.
# It restores .env and rebuilds the PKI with the normal lifetime afterwards (also on failure).
# Refuses to run unless CONFIRM_RENEWAL_TEST=1 or CI=true.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ "${CI:-}" != true ] && [ "${CONFIRM_RENEWAL_TEST:-}" != 1 ]; then
  echo "error: this test destroys the local PKI and volumes; set CONFIRM_RENEWAL_TEST=1 to proceed" >&2
  exit 1
fi

LIFETIME=6m
LIFETIME_SECONDS=360
name=hello.lab.internal
# Test override: Caddy checks for renewals every 20s (default 10m is longer than the 6m lifetime).
COMPOSE=(docker compose -f compose.yaml -f infra/ingress/compose.renewal-test.yaml)

[ -f .env ] || cp .env.example .env
saved_env=$(mktemp)
cp .env "$saved_env"

set -a
# shellcheck disable=SC1091
. ./.env
set +a
PKI_OFFLINE_DIR="${PKI_OFFLINE_DIR:-$HOME/lab-pki-offline}"
bind=${INGRESS_BIND_ADDR:-127.0.0.1}

wipe_pki() {
  rm -f pki/certs/*.crt pki/config/ca.json pki/secrets/ca_password pki/secrets/intermediate_ca_key
  rm -f "$PKI_OFFLINE_DIR/root_ca.key" "$PKI_OFFLINE_DIR/root_ca_password"
}
dump() {
  "${COMPOSE[@]}" ps -a || true
  "${COMPOSE[@]}" logs --no-color --tail=80 ingress step-ca || true
}
cleanup() {
  "${COMPOSE[@]}" down -v >/dev/null 2>&1 || true
  wipe_pki
  cp "$saved_env" .env
  rm -f "$saved_env"
  # Normal PKI state again (normal LEAF_LIFETIME from the restored .env).
  ./scripts/pki-bootstrap.sh >/dev/null 2>&1 || echo "warning: could not rebuild the normal PKI" >&2
}
trap cleanup EXIT

"${COMPOSE[@]}" down -v >/dev/null 2>&1 || true
wipe_pki
# .env is git-ignored; scripts/pki-bootstrap.sh reads LEAF_LIFETIME from it.
{
  grep -v '^LEAF_LIFETIME=' .env || true
  echo "LEAF_LIFETIME=$LIFETIME"
} >.env.renewal.tmp
mv -f .env.renewal.tmp .env
./scripts/pki-bootstrap.sh >/dev/null
./scripts/ingress-render.sh >/dev/null
"${COMPOSE[@]}" up -d --wait --wait-timeout 180 step-ca ingress hello

fetch_leaf() {
  openssl s_client -connect "$bind:443" -servername "$name" </dev/null 2>/dev/null | openssl x509
}
epoch() { date -u -d "$1" +%s; }

# The first certificate is issued on demand; allow a short time for it.
leaf=""
for _ in $(seq 1 30); do
  leaf=$(fetch_leaf || true)
  [ -n "$leaf" ] && break
  sleep 2
done
if [ -z "$leaf" ]; then
  echo "FAIL AC-4 no certificate served for $name" >&2
  dump; exit 1
fi
serial1=$(openssl x509 -noout -serial <<<"$leaf" | cut -d= -f2)
end1=$(openssl x509 -noout -enddate <<<"$leaf" | cut -d= -f2)
start1=$(openssl x509 -noout -startdate <<<"$leaf" | cut -d= -f2)
span=$(( $(epoch "$end1") - $(epoch "$start1") ))
echo "initial leaf: serial=$serial1 notAfter=$end1 lifetime=${span}s"

if [ "$span" -lt $(( LIFETIME_SECONDS - 5 )) ] || [ "$span" -gt $(( LIFETIME_SECONDS + 120 )) ]; then
  echo "FAIL AC-4 leaf lifetime ${span}s, expected ~${LIFETIME_SECONDS}s" >&2
  dump; exit 1
fi

# Poll without touching anything until the serial and notAfter change, or the first cert expires.
deadline=$(epoch "$end1")
while :; do
  now=$(date -u +%s)
  if [ "$now" -ge "$deadline" ]; then
    echo "FAIL AC-4 certificate was not renewed before the original notAfter ($end1)" >&2
    dump; exit 1
  fi
  leaf=$(fetch_leaf || true)
  serial2=$(openssl x509 -noout -serial <<<"$leaf" 2>/dev/null | cut -d= -f2 || true)
  if [ -n "$serial2" ] && [ "$serial2" != "$serial1" ]; then
    end2=$(openssl x509 -noout -enddate <<<"$leaf" | cut -d= -f2)
    echo "renewed leaf: serial=$serial2 notAfter=$end2 ($((deadline - now))s before the old expiry)"
    if [ "$(epoch "$end2")" -le "$(epoch "$end1")" ]; then
      echo "FAIL AC-4 new notAfter is not later than the old one" >&2; dump; exit 1
    fi
    curl -fsS --max-time 20 --cacert pki/certs/root_ca.crt --resolve "$name:443:$bind" "https://$name/" >/dev/null
    echo "ok   AC-4 ingress certificate renewed unattended and still validates against the lab root"
    exit 0
  fi
  sleep 10
done
