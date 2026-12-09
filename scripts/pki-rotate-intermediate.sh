#!/usr/bin/env bash
# Spec 001 / T9 (AC-12, FR-8): replace the online intermediate CA. The root certificate stays
# unchanged, so clients keep trusting the same root. The root key is mounted read-only from
# PKI_OFFLINE_DIR into a one-shot, network-less container and is not copied anywhere.
# Usage: scripts/pki-rotate-intermediate.sh   (stack may be up; step-ca is recreated at the end)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$REPO_ROOT"

STEP_CLI_IMAGE="smallstep/step-cli:0.31.0@sha256:107e8497646c0e7c06cc5b6fd6fa13b5d2001909df6d7da3706b8541ed42bddf"

if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi
INTERMEDIATE_LIFETIME="${INTERMEDIATE_LIFETIME:-43800h}"
PKI_OFFLINE_DIR="${PKI_OFFLINE_DIR:-$HOME/lab-pki-offline}"
[[ "$INTERMEDIATE_LIFETIME" =~ ^[0-9]+[smh]$ ]] || { echo "error: INTERMEDIATE_LIFETIME must be a Go duration like 43800h" >&2; exit 1; }

for f in pki/certs/root_ca.crt pki/certs/intermediate_ca.crt pki/secrets/ca_password pki/secrets/intermediate_ca_key \
  "$PKI_OFFLINE_DIR/root_ca.key" "$PKI_OFFLINE_DIR/root_ca_password"; do
  [ -f "$f" ] || { echo "error: missing $f (is the PKI bootstrapped and the offline dir mounted?)" >&2; exit 1; }
done
OFFLINE_ABS="$(cd "$PKI_OFFLINE_DIR" && pwd -P)"
case "$OFFLINE_ABS/" in
  "$REPO_ROOT"/*) echo "error: PKI_OFFLINE_DIR is inside the repository" >&2; exit 1 ;;
esac

root_fp_before="$(openssl x509 -noout -fingerprint -sha256 -in pki/certs/root_ca.crt)"
old_fp="$(openssl x509 -noout -fingerprint -sha256 -in pki/certs/intermediate_ca.crt)"

# Work in a temp dir inside pki/ (git-ignored); the old pair is archived, not deleted.
umask 077
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
work="pki/.rotate-$stamp"
mkdir -p "$work"
trap 'rm -rf "$work"' EXIT

docker run --rm --user "$(id -u):$(id -g)" --network none \
  -v "$REPO_ROOT/pki:/pki" -v "$OFFLINE_ABS:/offline:ro" \
  --entrypoint step "$STEP_CLI_IMAGE" \
  certificate create "Lab Intermediate CA" "/pki/.rotate-$stamp/intermediate_ca.crt" "/pki/.rotate-$stamp/intermediate_ca_key" \
  --profile intermediate-ca --not-after "$INTERMEDIATE_LIFETIME" \
  --ca /pki/certs/root_ca.crt --ca-key /offline/root_ca.key \
  --ca-password-file /offline/root_ca_password \
  --password-file /pki/secrets/ca_password

openssl verify -CAfile pki/certs/root_ca.crt "$work/intermediate_ca.crt"

# Archive the previous intermediate (its key stays password-encrypted).
mkdir -p "pki/archive/$stamp"
cp pki/certs/intermediate_ca.crt "pki/archive/$stamp/"
cp pki/secrets/intermediate_ca_key "pki/archive/$stamp/"

# Overwrite in place (same inode) so the Docker secret bind mount sees the new key.
cat "$work/intermediate_ca.crt" > pki/certs/intermediate_ca.crt
cat "$work/intermediate_ca_key" > pki/secrets/intermediate_ca_key
chmod 644 pki/certs/intermediate_ca.crt pki/secrets/intermediate_ca_key

[ "$(openssl x509 -noout -fingerprint -sha256 -in pki/certs/root_ca.crt)" = "$root_fp_before" ] \
  || { echo "error: root certificate changed" >&2; exit 1; }

if docker inspect step-ca >/dev/null 2>&1; then
  docker compose up -d --force-recreate --wait --wait-timeout 180 step-ca
fi

cat <<MSG
Intermediate rotated.
  old: $old_fp (archived in pki/archive/$stamp/)
  new: $(openssl x509 -noout -fingerprint -sha256 -in pki/certs/intermediate_ca.crt)
  root fingerprint unchanged: $root_fp_before
Leaf certificates renew from the new intermediate at their next renewal. To switch sooner,
clear the client's certificate storage and restart it (see infra/step-ca/README.md).
MSG
