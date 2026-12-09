#!/usr/bin/env bash
# Spec 001 / T8 (AC-4 configurable lifetime, AC-5 unattended renewal). Slow (~6 min); run by
# scripts/ci/nightly.sh. DESTRUCTIVE for local state: it tears the stack down with its volumes
# and recreates the PKI with a 6m leaf lifetime. Refuses to run unless CONFIRM_RENEWAL_TEST=1
# or CI=true, so it is not triggered by accident on a developer machine.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ "${CI:-}" != true ] && [ "${CONFIRM_RENEWAL_TEST:-}" != 1 ]; then
  echo "error: this test destroys the local PKI and volumes; set CONFIRM_RENEWAL_TEST=1 to proceed" >&2
  exit 1
fi

LIFETIME=6m
LIFETIME_SECONDS=360
COMPOSE=(docker compose -f compose.yaml -f infra/pki-sample/compose.renewal-test.yaml)

[ -f .env ] || cp .env.example .env
set -a
# shellcheck disable=SC1091
. ./.env
set +a
HOST=${SAMPLE_HOSTNAME:-sample.lab.internal}
PORT=8443
PKI_OFFLINE_DIR="${PKI_OFFLINE_DIR:-$HOME/lab-pki-offline}"

cleanup() {
  "${COMPOSE[@]}" down -v >/dev/null 2>&1 || true
}
dump() {
  "${COMPOSE[@]}" ps -a || true
  "${COMPOSE[@]}" logs --no-color --tail=80 pki-sample step-ca || true
}
trap cleanup EXIT

# Fresh PKI with the short leaf lifetime (generated material only; tracked files are kept).
"${COMPOSE[@]}" down -v >/dev/null 2>&1 || true
rm -f pki/certs/*.crt pki/config/ca.json pki/secrets/ca_password pki/secrets/intermediate_ca_key
rm -f "$PKI_OFFLINE_DIR/root_ca.key" "$PKI_OFFLINE_DIR/root_ca_password"
# .env is git-ignored; scripts/pki-bootstrap.sh reads LEAF_LIFETIME from it.
if grep -q '^LEAF_LIFETIME=' .env; then
  sed -i "s/^LEAF_LIFETIME=.*/LEAF_LIFETIME=$LIFETIME/" .env
else
  echo "LEAF_LIFETIME=$LIFETIME" >> .env
fi
./scripts/pki-bootstrap.sh >/dev/null
"${COMPOSE[@]}" up -d --wait --wait-timeout 180

fetch_leaf() {
  openssl s_client -connect "127.0.0.1:$PORT" -servername "$HOST" </dev/null 2>/dev/null | openssl x509
}
epoch() { date -u -d "$1" +%s; }

leaf=$(fetch_leaf)
serial1=$(openssl x509 -noout -serial <<<"$leaf" | cut -d= -f2)
end1=$(openssl x509 -noout -enddate <<<"$leaf" | cut -d= -f2)
start1=$(openssl x509 -noout -startdate <<<"$leaf" | cut -d= -f2)
span=$(( $(epoch "$end1") - $(epoch "$start1") ))
echo "initial leaf: serial=$serial1 notAfter=$end1 lifetime=${span}s"

# AC-4 (configurable lifetime): the leaf follows LEAF_LIFETIME (small slack for backdating).
if [ "$span" -lt $(( LIFETIME_SECONDS - 5 )) ] || [ "$span" -gt $(( LIFETIME_SECONDS + 120 )) ]; then
  echo "FAIL AC-4 leaf lifetime ${span}s, expected ~${LIFETIME_SECONDS}s" >&2
  dump; exit 1
fi
echo "ok   AC-4 leaf lifetime ${span}s follows LEAF_LIFETIME=$LIFETIME"

# AC-5: poll without touching anything until the serial changes or the first cert expires.
deadline=$(epoch "$end1")
while :; do
  now=$(date -u +%s)
  if [ "$now" -ge "$deadline" ]; then
    echo "FAIL AC-5 leaf was not renewed before the original notAfter ($end1)" >&2
    dump; exit 1
  fi
  leaf=$(fetch_leaf || true)
  serial2=$(openssl x509 -noout -serial <<<"$leaf" 2>/dev/null | cut -d= -f2 || true)
  if [ -n "$serial2" ] && [ "$serial2" != "$serial1" ]; then
    end2=$(openssl x509 -noout -enddate <<<"$leaf" | cut -d= -f2)
    echo "renewed leaf: serial=$serial2 notAfter=$end2 ($((deadline - now))s before the old expiry)"
    if [ "$(epoch "$end2")" -le "$(epoch "$end1")" ]; then
      echo "FAIL AC-5 new notAfter is not later than the old one" >&2; dump; exit 1
    fi
    curl -fsS --max-time 20 --cacert pki/certs/root_ca.crt --resolve "$HOST:$PORT:127.0.0.1" "https://$HOST:$PORT" >/dev/null
    echo "ok   AC-5 leaf renewed unattended and still validates against the lab root"
    exit 0
  fi
  sleep 10
done
