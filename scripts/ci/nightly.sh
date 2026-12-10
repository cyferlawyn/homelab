#!/usr/bin/env bash
# CI hook for the human-owned Nightly workflow (slow checks). Agents may edit this.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

# Spec 001 / T8: unattended renewal with a 6m leaf lifetime (~6 min).
if [ -x scripts/pki-test-renewal.sh ]; then
  ./scripts/pki-test-renewal.sh
fi

# Spec 003 / T9: unattended renewal of the ingress certificate (~6 min).
if [ -x scripts/ingress-test-renewal.sh ]; then
  ./scripts/ingress-test-renewal.sh
fi

# Spec 005 / T1: retention enforcement with a throw-away store (AC-6); the lab stack is untouched.
if [ -x scripts/logs-test-retention.sh ]; then
  ./scripts/logs-test-retention.sh
fi
