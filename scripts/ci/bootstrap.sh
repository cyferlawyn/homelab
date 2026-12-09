#!/usr/bin/env bash
# CI hook: runs before `docker compose up` in the smoke job. Agents may edit this
# (workflow files are human-owned), e.g. to run capability bootstrap scripts.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

# Spec 001: create the PKI (root key goes to PKI_OFFLINE_DIR outside the repo).
if [ -x scripts/pki-bootstrap.sh ]; then
  ./scripts/pki-bootstrap.sh
fi

# Spec 002: CI .env (host IP = runner's primary address) and the rendered hosts file.
# The runner's .env is throw-away and git-ignored. Plain assignments only, no secrets.
if [ -x scripts/dns-render.sh ]; then
  host_ip=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -n 1)
  if [ -z "$host_ip" ]; then
    echo "bootstrap: cannot determine the runner's primary IPv4 address" >&2
    exit 1
  fi
  {
    if [ -f .env ]; then
      grep -vE '^(LAB_HOST_IPV4|DNS_BIND_ADDR|DNS_ALLOWED_CIDR)=' .env || true
    fi
    echo "LAB_HOST_IPV4=$host_ip"
    echo "DNS_BIND_ADDR=$host_ip"
    echo "DNS_ALLOWED_CIDR=172.31.53.0/24"
  } >.env.ci.tmp
  mv -f .env.ci.tmp .env
  ./scripts/dns-render.sh
fi

# Spec 003: ingress binds the runner IP (same as DNS); render routes and lab-pki aliases.
if [ -x scripts/ingress-render.sh ]; then
  host_ip=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -n 1)
  if [ -z "$host_ip" ]; then
    echo "bootstrap: cannot determine the runner's primary IPv4 address" >&2
    exit 1
  fi
  {
    if [ -f .env ]; then
      grep -vE '^INGRESS_BIND_ADDR=' .env || true
    fi
    echo "INGRESS_BIND_ADDR=$host_ip"
  } >.env.ci.tmp
  mv -f .env.ci.tmp .env
  ./scripts/ingress-render.sh
fi
