#!/usr/bin/env bash
# Spec 001 / T3: create the two-tier PKI. The ROOT KEY is written only to
# PKI_OFFLINE_DIR (outside the repo); the stack only receives the root
# certificate and the password-encrypted intermediate key.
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
ROOT_LIFETIME="${ROOT_LIFETIME:-87600h}"
INTERMEDIATE_LIFETIME="${INTERMEDIATE_LIFETIME:-43800h}"
LEAF_LIFETIME="${LEAF_LIFETIME:-720h}"
CA_HOSTNAME="${CA_HOSTNAME:-ca.lab.internal}"
PKI_OFFLINE_DIR="${PKI_OFFLINE_DIR:-$HOME/lab-pki-offline}"

# Reject anything that could inject into the sed template or step arguments.
for v in ROOT_LIFETIME INTERMEDIATE_LIFETIME LEAF_LIFETIME; do
  [[ "${!v}" =~ ^[0-9]+[smh]$ ]] || { echo "error: $v must be a Go duration like 720h" >&2; exit 1; }
done
[[ "$CA_HOSTNAME" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "error: invalid CA_HOSTNAME" >&2; exit 1; }

# The root key directory must not be inside the working tree.
mkdir -p "$PKI_OFFLINE_DIR"
OFFLINE_ABS="$(cd "$PKI_OFFLINE_DIR" && pwd -P)"
case "$OFFLINE_ABS/" in
  "$REPO_ROOT"/*)
    echo "error: PKI_OFFLINE_DIR ($OFFLINE_ABS) is inside the repository; choose a path outside $REPO_ROOT" >&2
    exit 1 ;;
esac

if [ -e pki/certs/root_ca.crt ] || [ -e "$OFFLINE_ABS/root_ca.key" ]; then
  echo "error: PKI already exists (pki/certs/root_ca.crt or $OFFLINE_ABS/root_ca.key). Refusing to overwrite." >&2
  exit 1
fi

mkdir -p pki/certs pki/secrets pki/config
chmod 700 "$OFFLINE_ABS"
umask 077

# Passwords: one for the root key (stays offline), one for the intermediate key (Docker secret).
openssl rand -base64 33 > "$OFFLINE_ABS/root_ca_password"
openssl rand -base64 33 > pki/secrets/ca_password

step() {
  docker run --rm --user "$(id -u):$(id -g)" --network none \
    -v "$REPO_ROOT/pki:/pki" -v "$OFFLINE_ABS:/offline" \
    --entrypoint step "$STEP_CLI_IMAGE" "$@"
}

step certificate create "Lab Root CA" /pki/certs/root_ca.crt /offline/root_ca.key \
  --profile root-ca --not-after "$ROOT_LIFETIME" \
  --password-file /offline/root_ca_password

step certificate create "Lab Intermediate CA" /pki/certs/intermediate_ca.crt /pki/secrets/intermediate_ca_key \
  --profile intermediate-ca --not-after "$INTERMEDIATE_LIFETIME" \
  --ca /pki/certs/root_ca.crt --ca-key /offline/root_ca.key \
  --ca-password-file /offline/root_ca_password \
  --password-file /pki/secrets/ca_password

chmod 644 pki/certs/*.crt
# Readable by the step-ca container user; protected by encryption and the git-ignored pki/ dir.
chmod 644 pki/secrets/ca_password pki/secrets/intermediate_ca_key

sed -e "s|@CA_HOSTNAME@|$CA_HOSTNAME|g" -e "s|@LEAF_LIFETIME@|$LEAF_LIFETIME|g" \
  infra/step-ca/ca.json.tmpl > pki/config/ca.json
# umask 077 above made this 600; the step-ca container user (different uid) must be able to read it. No secrets inside.
chmod 644 pki/config/ca.json

openssl verify -CAfile pki/certs/root_ca.crt pki/certs/intermediate_ca.crt

cat <<MSG

PKI created.
  Root cert:     pki/certs/root_ca.crt
  Intermediate:  pki/certs/intermediate_ca.crt (+ encrypted key in pki/secrets/)
  ROOT KEY:      $OFFLINE_ABS/root_ca.key  (password in root_ca_password)
Move $OFFLINE_ABS to offline storage and back it up; do not leave it on this host.
MSG
