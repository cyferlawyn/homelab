#!/usr/bin/env bash
# Spec 005 / T1: bootstrap for the log aggregation capability. Idempotent.
#  - creates infra/logs/secrets/logs_password (random, mode 0600) if absent; never overwrites it
#  - sets DOCKER_GID in .env from the group of the Docker socket if it is not set yet
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

secret=infra/logs/secrets/logs_password
if [ -s "$secret" ]; then
  chmod 0600 "$secret"
  echo "logs-bootstrap: $secret exists, left unchanged"
else
  mkdir -p infra/logs/secrets
  umask 077
  head -c 48 /dev/urandom | base64 | tr -d '/+=\n' | head -c 40 >"$secret.tmp"
  mv -f "$secret.tmp" "$secret"
  chmod 0600 "$secret"
  echo "logs-bootstrap: created $secret"
fi

touch .env
if grep -Eq '^DOCKER_GID=[0-9]+$' .env; then
  echo "logs-bootstrap: DOCKER_GID already set in .env"
else
  gid=$(stat -c %g /var/run/docker.sock 2>/dev/null || echo 999)
  { grep -vE '^DOCKER_GID=' .env || true; echo "DOCKER_GID=$gid"; } >.env.logs.tmp
  mv -f .env.logs.tmp .env
  echo "logs-bootstrap: DOCKER_GID=$gid written to .env"
fi

# Group of the host journal directory (systemd-journal), so the unprivileged collector can read it.
if grep -Eq '^JOURNAL_GID=[0-9]+$' .env; then
  echo "logs-bootstrap: JOURNAL_GID already set in .env"
else
  jgid=$(stat -c %g /var/log/journal 2>/dev/null || stat -c %g /run/log/journal 2>/dev/null || echo 0)
  { grep -vE '^JOURNAL_GID=' .env || true; echo "JOURNAL_GID=$jgid"; } >.env.logs.tmp
  mv -f .env.logs.tmp .env
  echo "logs-bootstrap: JOURNAL_GID=$jgid written to .env"
fi
