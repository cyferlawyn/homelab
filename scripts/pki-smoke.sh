#!/usr/bin/env bash
# Spec 001 smoke checks (AC-1,2,3,4,6,7,9,10,11,12,13). Expects the stack to be up and healthy
# (`docker compose up -d --wait`) after scripts/pki-bootstrap.sh.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

ROOT=pki/certs/root_ca.crt
INTER=pki/certs/intermediate_ca.crt
HOST=${SAMPLE_HOSTNAME:-sample.lab.internal}
PORT=8443
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

epoch() { date -u -d "$1" +%s; }
# Days between notBefore and notAfter of the PEM on stdin.
validity_days() {
  local cert s e
  cert=$(cat)
  s=$(openssl x509 -noout -startdate <<<"$cert" | cut -d= -f2)
  e=$(openssl x509 -noout -enddate <<<"$cert" | cut -d= -f2)
  echo $(( ($(epoch "$e") - $(epoch "$s")) / 86400 ))
}
# within VALUE EXPECTED TOLERANCE
within() {
  local d=$(( $1 - $2 ))
  [ "${d#-}" -le "$3" ]
}
fetch_leaf() {
  openssl s_client -connect "127.0.0.1:$PORT" -servername "$HOST" </dev/null 2>/dev/null | openssl x509
}
root_fp() { openssl x509 -noout -fingerprint -sha256 -in "$ROOT"; }
sample_curl() {
  curl -fsS --max-time 20 --cacert "$ROOT" --resolve "$HOST:$PORT:127.0.0.1" "https://$HOST:$PORT"
}

# AC-1: step-ca healthy
if [ "$(docker inspect -f '{{.State.Health.Status}}' step-ca)" = healthy ]; then
  ok "AC-1 step-ca healthy"
else bad "AC-1 step-ca not healthy"; fi

# AC-2: HTTPS validates against the lab root, no -k
if sample_curl >/dev/null; then ok "AC-2 curl validates against lab root"; else bad "AC-2 curl failed"; fi

# AC-3: full chain presented and verifies
rc=0
out=$(openssl s_client -connect "127.0.0.1:$PORT" -servername "$HOST" -CAfile "$ROOT" \
  -verify_return_error -verify_hostname "$HOST" -showcerts </dev/null 2>&1) || rc=$?
n=$(grep -c 'BEGIN CERTIFICATE' <<<"$out" || true)
if [ "$rc" -eq 0 ] && [ "$n" -ge 2 ]; then ok "AC-3 verify ok, $n certs presented"; else bad "AC-3 rc=$rc certs=$n"; fi

# AC-4: validity periods (defaults 30d / 5y / 10y, small slack for leap days)
if [ "${LEAF_LIFETIME:-720h}" = 720h ]; then
  d=$(fetch_leaf | validity_days)
  if within "$d" 30 1; then ok "AC-4 leaf ${d}d"; else bad "AC-4 leaf ${d}d != 30d"; fi
fi
d=$(validity_days <"$INTER")
if within "$d" 1825 2; then ok "AC-4 intermediate ${d}d"; else bad "AC-4 intermediate ${d}d != ~5y"; fi
d=$(validity_days <"$ROOT")
if within "$d" 3650 3; then ok "AC-4 root ${d}d"; else bad "AC-4 root ${d}d != ~10y"; fi

# AC-6: lab-pki is internal and step-ca has no egress
if [ "$(docker network inspect -f '{{.Internal}}' lab-pki)" = true ]; then
  ok "AC-6 lab-pki internal"
else bad "AC-6 lab-pki not internal"; fi
rc=0
docker exec step-ca wget -q -T 3 -O /dev/null https://example.com >/dev/null 2>&1 || rc=$?
# 126/127 would mean wget is missing, which proves nothing.
if [ "$rc" -ne 0 ] && [ "$rc" -ne 126 ] && [ "$rc" -ne 127 ]; then
  ok "AC-6 step-ca egress blocked"
else bad "AC-6 egress test inconclusive or open (rc=$rc)"; fi

# AC-7: root key absent from the CA host, and the check detects a planted key
if bash scripts/pki-check-root-key-absent.sh; then ok "AC-7 root key absent"; else bad "AC-7 root key present"; fi
if bash scripts/pki-check-root-key-absent.sh --self-test; then ok "AC-7 negative test detects planted key"; else bad "AC-7 negative test"; fi

# AC-9: no key/password files tracked other than examples
if git ls-files | grep -Ei '\.key$|password|_key$' | grep -v '\.example$' | grep .; then
  bad "AC-9 non-example key/password file tracked"
else ok "AC-9 no tracked key/password files"; fi

# AC-11: compose config assertions
if ./scripts/pki-check-config.sh; then ok "AC-11 config assertions"; else bad "AC-11 config assertions"; fi

# AC-10: persistence across down/up (volumes kept)
fp_before=$(root_fp)
serial_before=$(fetch_leaf | openssl x509 -noout -serial)
docker compose down
docker compose up -d --wait --wait-timeout 180
fp_after=$(root_fp)
serial_after=$(fetch_leaf | openssl x509 -noout -serial)
if [ "$fp_before" = "$fp_after" ]; then ok "AC-10 root fingerprint unchanged"; else bad "AC-10 root fingerprint changed"; fi
if [ "$serial_before" = "$serial_after" ] && sample_curl >/dev/null; then
  ok "AC-10 leaf persisted and verifies"
else bad "AC-10 leaf changed or no longer verifies"; fi

# AC-12: rotate the intermediate; root unchanged, a new leaf validates against the unchanged root
fp_root=$(root_fp)
inter_before=$(openssl x509 -noout -fingerprint -sha256 -in "$INTER")
bash scripts/pki-rotate-intermediate.sh >/dev/null
inter_after=$(openssl x509 -noout -fingerprint -sha256 -in "$INTER")
if [ "$inter_before" != "$inter_after" ]; then ok "AC-12 intermediate replaced"; else bad "AC-12 intermediate unchanged"; fi
if [ "$fp_root" = "$(root_fp)" ]; then ok "AC-12 root unchanged"; else bad "AC-12 root changed"; fi
# Force the sample client to obtain a fresh leaf from the new intermediate.
docker compose exec -T pki-sample sh -c 'rm -rf /data/caddy/certificates'
docker compose restart pki-sample
docker compose up -d --wait --wait-timeout 180
if sample_curl >/dev/null; then ok "AC-12 new leaf validates against unchanged root"; else bad "AC-12 new leaf does not validate"; fi
if openssl verify -CAfile "$ROOT" -untrusted "$INTER" <(fetch_leaf) >/dev/null 2>&1; then
  ok "AC-12 new leaf chains via the new intermediate"
else bad "AC-12 new leaf does not chain via the new intermediate"; fi

# AC-13: manual one-off certificate validates against the lab root
rm -rf pki/manual/appliance.lab.internal
if bash scripts/pki-issue-manual.sh appliance.lab.internal >/dev/null \
  && openssl verify -CAfile "$ROOT" -untrusted "$INTER" pki/manual/appliance.lab.internal/cert.crt >/dev/null 2>&1 \
  && openssl x509 -noout -ext subjectAltName -in pki/manual/appliance.lab.internal/cert.crt | grep -q 'appliance.lab.internal'; then
  ok "AC-13 manual certificate validates against the lab root"
else bad "AC-13 manual certificate failed"; fi
rm -rf pki/manual/appliance.lab.internal

exit "$fail"
