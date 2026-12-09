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

# Mailpit cannot reload its SMTP certificate (SIGHUP kills it): restart it when mon-tls has renewed
# the certificate since mailpit started.
if [ "$(docker inspect -f '{{.State.Running}}' mailpit 2>/dev/null || true)" = true ]; then
  started=$(date -d "$(docker inspect -f '{{.State.StartedAt}}' mailpit)" +%s)
  cert_mtime=$(docker exec mon-tls sh -c 'stat -c %Y "$(find /data/caddy/certificates -name mailpit.mon.lab.internal.crt | head -n 1)"' 2>/dev/null || echo 0)
  if [ "$cert_mtime" -gt "$started" ]; then
    docker restart mailpit >/dev/null
    echo "monitoring-reload: mailpit restarted (renewed SMTP certificate)"
  fi
fi
