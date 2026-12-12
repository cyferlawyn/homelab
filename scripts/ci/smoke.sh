#!/usr/bin/env bash
# CI hook: replaces the generic `docker compose up` check in the smoke job.
# Agents extend this (T6 adds the PKI assertions). On failure it prints container
# state and logs, because the job's teardown removes the containers afterwards.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

dump() {
  echo "::group::smoke diagnostics"
  docker compose ps -a || true
  docker compose logs --no-color --tail=100 || true
  docker compose ps -aq | while read -r c; do
    docker inspect -f '{{.Name}} status={{.State.Status}} exit={{.State.ExitCode}} health={{if .State.Health}}{{.State.Health.Status}}{{end}}' "$c" || true
    docker inspect -f '{{if .State.Health}}{{range .State.Health.Log}}{{.Output}}{{end}}{{end}}' "$c" | tail -n 20 || true
  done
  echo "--- uid of runner: $(id -u); pki permissions:"
  ls -lnR pki 2>/dev/null || true
  echo "::endgroup::"
}

if ! docker compose up -d --wait --wait-timeout 180; then
  dump
  exit 1
fi
docker compose ps

# Spec 001: PKI assertions.
if [ -x scripts/pki-smoke.sh ]; then
  if ! ./scripts/pki-smoke.sh; then
    dump
    exit 1
  fi
fi

# Spec 001 AC-8: trust-install docs and root export.
if [ -x scripts/pki-docs-check.sh ]; then
  if ! ./scripts/pki-docs-check.sh; then
    dump
    exit 1
  fi
fi

# Spec 011 AC-6, AC-7, AC-8, AC-10: a freshly started stack has no stopped container, only Watchdog fires,
# the CA stays hardened and a restart keeps its state. Runs early on purpose: the later smoke scripts create
# and remove throw-away containers, and ContainerDown keeps alerting for a day about a service that vanished.
if [ -x scripts/hygiene-smoke.sh ]; then
  if ! ./scripts/hygiene-smoke.sh; then
    dump
    exit 1
  fi
fi

# Spec 002 AC-7, AC-11: DNS docs headings and link.
if [ -x scripts/dns-docs-check.sh ]; then
  if ! ./scripts/dns-docs-check.sh; then
    dump
    exit 1
  fi
fi

# Spec 002: local DNS assertions (AC-1, 2, 8, 9, 10).
if [ -x scripts/dns-smoke.sh ]; then
  if ! ./scripts/dns-smoke.sh; then
    dump
    exit 1
  fi
fi

# Spec 003 AC-14: ingress README headings and links.
if [ -x scripts/ingress-docs-check.sh ]; then
  if ! ./scripts/ingress-docs-check.sh; then
    dump
    exit 1
  fi
fi

# Spec 003 AC-9, AC-13: compose, bind-address and Caddyfile checks.
if [ -x scripts/ingress-compose-check.sh ]; then
  if ! ./scripts/ingress-compose-check.sh; then
    dump
    exit 1
  fi
fi

# Spec 005 AC-6, AC-7, AC-14: logs README headings, retention name and disk bound.
if [ -x scripts/logs-docs-check.sh ]; then
  if ! ./scripts/logs-docs-check.sh; then
    dump
    exit 1
  fi
fi

# Spec 005 AC-1, 6, 7, 12: static compose checks for the log services.
if [ -x scripts/logs-compose-check.sh ]; then
  if ! ./scripts/logs-compose-check.sh; then
    dump
    exit 1
  fi
fi

# Spec 005 AC-2, 3, 4, 8, 9, 10, 11, 13, 15: marker emitter, search, recreate/restart resilience, auth and TLS.
# Placed before the ingress smoke, which restarts the stack.
if [ -x scripts/logs-smoke.sh ]; then
  if ! ./scripts/logs-smoke.sh; then
    dump
    exit 1
  fi
fi

# Spec 003: ingress assertions (AC-1, 2, 3, 5, 8, 12, 15). Restarts the stack (down/up) at the end.
if [ -x scripts/ingress-smoke.sh ]; then
  if ! ./scripts/ingress-smoke.sh; then
    dump
    exit 1
  fi
fi

# Spec 004 AC-8, AC-18: monitoring README headings and limits.
if [ -x scripts/monitoring-docs-check.sh ]; then
  if ! ./scripts/monitoring-docs-check.sh; then
    dump
    exit 1
  fi
fi

# Spec 011 AC-5: the certificate and container-down rules hold no hard-coded job, instance or service name.
if [ -x scripts/monitoring-rules-check.sh ]; then
  if ! ./scripts/monitoring-rules-check.sh; then
    dump
    exit 1
  fi
fi

# Spec 004 AC-11, AC-16, AC-17: static compose and TLS checks.
if [ -x scripts/monitoring-compose-check.sh ]; then
  if ! ./scripts/monitoring-compose-check.sh; then
    dump
    exit 1
  fi
fi
if [ -x scripts/monitoring-check-tls.sh ]; then
  if ! ./scripts/monitoring-check-tls.sh; then
    dump
    exit 1
  fi
fi

# Spec 004: monitoring assertions (AC-1, 2, 3, 7, 8, 10, 11, 12, 14). Restarts the stack (down/up) at the end.
if [ -x scripts/monitoring-smoke.sh ]; then
  if ! ./scripts/monitoring-smoke.sh; then
    dump
    exit 1
  fi
fi

# Spec 004 end-to-end alert tests (AC-4, 5, 9, 13). Timings are shortened inside the script
# (MON_DOWN_FOR=30s, lowered certificate threshold); each mode restores the stack.
if [ -x scripts/monitoring-test-alerts.sh ]; then
  for mode in cert down discover oneshot self; do
    if ! ./scripts/monitoring-test-alerts.sh "$mode"; then
      dump
      exit 1
    fi
  done
fi
