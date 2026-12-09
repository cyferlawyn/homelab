#!/usr/bin/env bash
# Spec 001 / T10 (AC-13, FR-14): issue a one-off certificate for a device that cannot run an ACME
# client. Signs with the intermediate key in a one-shot, network-less container; the root key is
# not involved. Output goes to pki/manual/<name>/ (git-ignored).
# Usage: scripts/pki-issue-manual.sh <dns-name> [extra-san ...]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$REPO_ROOT"

STEP_CLI_IMAGE="smallstep/step-cli:0.31.0@sha256:107e8497646c0e7c06cc5b6fd6fa13b5d2001909df6d7da3706b8541ed42bddf"

if [ $# -lt 1 ]; then
  echo "usage: $0 <dns-name> [extra-san ...]" >&2
  exit 2
fi
NAME="$1"
shift

if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi
LEAF_LIFETIME="${LEAF_LIFETIME:-720h}"
[[ "$LEAF_LIFETIME" =~ ^[0-9]+[smh]$ ]] || { echo "error: LEAF_LIFETIME must be a Go duration like 720h" >&2; exit 1; }
for n in "$NAME" "$@"; do
  [[ "$n" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || { echo "error: invalid name '$n'" >&2; exit 1; }
done

for f in pki/certs/root_ca.crt pki/certs/intermediate_ca.crt pki/secrets/intermediate_ca_key pki/secrets/ca_password; do
  [ -f "$f" ] || { echo "error: missing $f (run scripts/pki-bootstrap.sh first)" >&2; exit 1; }
done

out="pki/manual/$NAME"
if [ -e "$out" ]; then
  echo "error: $out already exists; remove it to re-issue" >&2
  exit 1
fi
umask 077
mkdir -p "$out"

sans=(--san "$NAME")
for s in "$@"; do sans+=(--san "$s"); done

# The appliance key is written unencrypted (devices usually cannot prompt); protect the file.
docker run --rm --user "$(id -u):$(id -g)" --network none \
  -v "$REPO_ROOT/pki:/pki" \
  --entrypoint step "$STEP_CLI_IMAGE" \
  certificate create "$NAME" "/pki/manual/$NAME/cert.crt" "/pki/manual/$NAME/cert.key" \
  --profile leaf --not-after "$LEAF_LIFETIME" "${sans[@]}" \
  --ca /pki/certs/intermediate_ca.crt --ca-key /pki/secrets/intermediate_ca_key \
  --ca-password-file /pki/secrets/ca_password \
  --no-password --insecure --bundle

# --bundle appends the intermediate, so cert.crt is the full chain the appliance should serve.
openssl verify -CAfile pki/certs/root_ca.crt -untrusted pki/certs/intermediate_ca.crt "$out/cert.crt"

cat <<MSG
Issued $NAME (valid $LEAF_LIFETIME, no automatic renewal):
  certificate chain: $out/cert.crt
  private key:       $out/cert.key  (unencrypted; keep it secret)
Re-issue before expiry; install both files on the device.
MSG
