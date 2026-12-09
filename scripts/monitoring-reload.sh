#!/usr/bin/env bash
# Apply monitoring configuration changes without restarting anything (spec 004, AC-9, FR-9).
#
#   1. scripts/monitoring-render.sh   (scrape files, rules, Alertmanager config -> rendered/)
#   2. SIGHUP prometheus and alertmanager (reload; the lifecycle API stays disabled)
#
# Idempotent. A container that is not running is skipped; the next `docker compose up -d` picks the
# rendered files up.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

./scripts/monitoring-render.sh

for container in prometheus alertmanager; do
  if [ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null || true)" = true ]; then
    docker kill -s HUP "$container" >/dev/null
    echo "monitoring-reload: $container reloaded (SIGHUP)"
  else
    echo "monitoring-reload: $container is not running; rendered only"
  fi
done
