#!/usr/bin/env bash
# Spec 005 AC-9: nothing is lost while the collector or the store is down (within the json-file window).
# shellcheck source=scripts/logs-smoke.d/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Whatever happens, leave both services running.
extra_cleanup+=("docker compose start logcollector victorialogs")

docker compose stop logcollector >/dev/null 2>&1
m3=$(new_mark)
emit "$m3"
docker compose start logcollector >/dev/null 2>&1
if poll "\"$m3\"" "$poll_timeout" >/dev/null; then ok "AC-9 marker written while logcollector was stopped found after restart"; else bad "AC-9 marker lost across a collector restart"; fi

docker compose stop victorialogs >/dev/null 2>&1
m4=$(new_mark)
emit "$m4"
sleep 5
docker compose start victorialogs >/dev/null 2>&1
docker compose up -d --wait --wait-timeout 120 victorialogs logcollector >/dev/null 2>&1 || true
if poll "\"$m4\"" 120 >/dev/null; then ok "AC-9 marker written while victorialogs was stopped found after restart"; else bad "AC-9 marker lost across a store restart"; fi

finish
