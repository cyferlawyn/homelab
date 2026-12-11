#!/usr/bin/env bash
# Spec 004 AC-16, AC-17, NFR-3, NFR-4, NFR-5: static assertions on the monitoring services in the
# resolved compose config: healthcheck, restart policy, json-file logging, image pinned by tag and
# digest (never latest), no privileged, no published ports, and no Docker socket except the documented
# read-only telegraf exception. Also checks that no secret input is tracked except *.example.
# Usage: monitoring-compose-check.sh [compose-config.json]
# Default: `docker compose config --format json`. Exits non-zero if an assertion fails
# (negative tests feed a modified copy).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

cfg_file=${1:-}
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

if [ -n "$cfg_file" ]; then
  cfg=$(cat "$cfg_file")
else
  cfg=$(docker compose config --format json)
fi

services="prometheus alertmanager mailpit mon-tls node-exporter telegraf blackbox"

for name in $services; do
  svc=$(jq -c --arg n "$name" '.services[$n] // empty' <<<"$cfg")
  if [ -z "$svc" ]; then
    bad "$name: service missing from compose config"
    continue
  fi
  q() { jq -r "$1" <<<"$svc"; }
  if [ "$(q '(.healthcheck.test // []) | length > 0')" = true ]; then ok "$name: healthcheck defined"; else bad "$name: no healthcheck"; fi
  if [ "$(q '.restart // ""')" = unless-stopped ]; then ok "$name: restart unless-stopped"; else bad "$name: restart policy is not unless-stopped"; fi
  if [ "$(q '.logging.driver // ""')" = json-file ] && [ "$(q '.logging.options["max-size"] // ""')" != "" ]; then
    ok "$name: logging json-file with limits"
  else bad "$name: logging not json-file with max-size"; fi
  img=$(q '.image // ""')
  if [ -z "$img" ] || [[ $img == *:latest* ]]; then
    bad "$name: image '$img' is empty or latest"
  elif [[ $img =~ :[^/@]+@sha256:[0-9a-f]{64}$ ]]; then
    ok "$name: image pinned by tag and digest"
  else
    bad "$name: image '$img' is not pinned by tag and @sha256 digest"
  fi
  if [ "$(q '.privileged // false')" = true ]; then bad "$name: privileged"; else ok "$name: not privileged"; fi
  if [ "$(q '(.ports // []) | length')" = 0 ]; then ok "$name: no published ports"; else bad "$name: publishes ports"; fi
  # Docker socket: only telegraf, and only read-only (NFR-3 documented exception).
  socks=$(q '[.volumes[]? | select((.source // "") | test("docker\\.sock"))] | length')
  if [ "$socks" = 0 ]; then
    ok "$name: no Docker socket"
  elif [ "$name" = telegraf ] && [ "$(q '[.volumes[]? | select((.source // "") | test("docker\\.sock")) | select(.read_only == true)] | length')" = "$socks" ]; then
    ok "$name: Docker socket mounted read-only (documented exception)"
  else
    bad "$name: mounts the Docker socket (only telegraf may, read-only)"
  fi
done

# No image anywhere without a tag/digest, and none using latest (NFR-4).
if jq -e '[.services[].image // empty | select(test(":latest($|@)") or ((split("/") | last) | test("[:@]") | not))] | length == 0' <<<"$cfg" >/dev/null; then
  ok "no unpinned/latest images in compose config"
else bad "compose config has an image without a tag or with :latest"; fi

# No service other than telegraf mounts the Docker socket (covers services outside the monitoring list),
# except logcollector (spec 005, owner-approved read-only exception, checked by scripts/logs-compose-check.sh).
others=$(jq -r '[.services | to_entries[] | select(.key != "telegraf" and .key != "logcollector") | select([.value.volumes[]? | (.source // "") | select(test("docker\\.sock"))] | length > 0) | .key] | join(" ")' <<<"$cfg")
if [ -z "$others" ]; then ok "only telegraf (and the spec 005 logcollector) mount the Docker socket"; else bad "Docker socket mounted by: $others"; fi

# --- Repo hygiene (AC-16): secret inputs only as *.example ---
tracked=$(git ls-files)
if grep -qx '.env.example' <<<"$tracked"; then ok ".env.example tracked"; else bad ".env.example not tracked"; fi
if grep -Eq '(^|/)\.env($|\.)' <<<"$(grep -v '\.example$' <<<"$tracked")"; then bad "a non-example .env file is tracked"; else ok "no .env tracked (only *.example)"; fi
if grep -q '^infra/monitoring/rendered/' <<<"$tracked"; then bad "infra/monitoring/rendered is tracked"; else ok "rendered monitoring files not tracked"; fi

exit "$fail"
