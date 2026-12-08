#!/usr/bin/env bash
# CI hook: runs before `docker compose up` in the smoke job. Agents may edit this
# (workflow files are human-owned), e.g. to run capability bootstrap scripts.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

# Spec 001: create the PKI (root key goes to PKI_OFFLINE_DIR outside the repo).
if [ -x scripts/pki-bootstrap.sh ]; then
  ./scripts/pki-bootstrap.sh
fi
