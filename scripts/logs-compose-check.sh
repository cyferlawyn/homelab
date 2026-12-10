#!/usr/bin/env bash
# Spec 005 AC-1, AC-6, AC-7, AC-12, NFR-2, NFR-3: static assertions on the log services in the resolved
# compose config: healthcheck, restart policy, json-file logging with limits, image pinned by tag and
# digest (never latest, never -enterprise), read-only rootfs, dropped capabilities, no-new-privileges,
# pids/memory limits, no published ports, not privileged, retention flags present, password from a
# Docker secret, and credentials tracked only as *.example.
# Usage: logs-compose-check.sh [compose-config.json]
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

services="victorialogs logcollector"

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
  elif [[ $img == *enterprise* ]]; then
    bad "$name: image '$img' is an enterprise tag"
  elif [[ $img =~ :[^/@]+@sha256:[0-9a-f]{64}$ ]]; then
    ok "$name: image pinned by tag and digest (open-source tag)"
  else
    bad "$name: image '$img' is not pinned by tag and @sha256 digest"
  fi
  if [ "$(q '.privileged // false')" = true ]; then bad "$name: privileged"; else ok "$name: not privileged"; fi
  if [ "$(q '(.ports // []) | length')" = 0 ]; then ok "$name: no published ports"; else bad "$name: publishes ports"; fi
  if [ "$(q '.read_only // false')" = true ]; then ok "$name: read_only rootfs"; else bad "$name: rootfs not read_only"; fi
  if [ "$(q '(.cap_drop // []) | index("ALL") != null')" = true ]; then ok "$name: cap_drop ALL"; else bad "$name: cap_drop does not contain ALL"; fi
  if [ "$(q '(.security_opt // []) | index("no-new-privileges:true") != null')" = true ]; then ok "$name: no-new-privileges"; else bad "$name: no-new-privileges missing"; fi
  if [ "$(q '(.pids_limit // 0) > 0')" = true ]; then ok "$name: pids_limit set"; else bad "$name: no pids_limit"; fi
  if [ "$(q '(.mem_limit // 0 | tonumber) > 0')" = true ]; then ok "$name: mem_limit set"; else bad "$name: no mem_limit"; fi
done

# --- victorialogs: retention flags, Basic Auth from a Docker secret, networks ---
vl=$(jq -c '.services.victorialogs // empty' <<<"$cfg")
if [ -n "$vl" ]; then
  has_flag() { jq -e --arg p "$1" '[.command[]? | select(startswith($p))] | length == 1' <<<"$vl" >/dev/null; }
  if has_flag "-retentionPeriod="; then ok "victorialogs: -retentionPeriod present"; else bad "victorialogs: -retentionPeriod missing"; fi
  if has_flag "-retention.maxDiskSpaceUsageBytes="; then ok "victorialogs: -retention.maxDiskSpaceUsageBytes present"; else bad "victorialogs: -retention.maxDiskSpaceUsageBytes missing"; fi
  if has_flag "-httpAuth.username="; then ok "victorialogs: Basic Auth user set"; else bad "victorialogs: -httpAuth.username missing"; fi
  if jq -e '[.command[]? | select(. == "-httpAuth.password=file:///run/secrets/logs_password")] | length == 1' <<<"$vl" >/dev/null &&
    jq -e '[.secrets[]? | select(.source == "logs_password")] | length == 1' <<<"$vl" >/dev/null; then
    ok "victorialogs: password read from the logs_password Docker secret"
  else bad "victorialogs: password not read from the logs_password Docker secret"; fi
  if jq -e '[.command[]? | select(test("^-httpAuth.password=[^f]"))] | length == 0' <<<"$vl" >/dev/null; then
    ok "victorialogs: no inline password"
  else bad "victorialogs: inline password in command"; fi
  if jq -e '(.environment // {}) | keys | map(select(test("PASS|SECRET|TOKEN"; "i"))) | length == 0' <<<"$vl" >/dev/null; then
    ok "victorialogs: no credential in environment"
  else bad "victorialogs: credential-looking environment variable"; fi
  if jq -e '(.networks // {}) | has("lab-logs") and has("lab-backend")' <<<"$vl" >/dev/null; then ok "victorialogs: on lab-logs and lab-backend"; else bad "victorialogs: not on lab-logs and lab-backend"; fi
fi
if jq -e '.networks["lab-logs"].internal == true' <<<"$cfg" >/dev/null; then ok "lab-logs is internal"; else bad "lab-logs is not internal"; fi

# --- logcollector: only lab-logs, read-only socket/journal mounts, no credential in env, socket exclusivity ---
lc=$(jq -c '.services.logcollector // empty' <<<"$cfg")
if [ -n "$lc" ]; then
  if jq -e '(.networks // {}) | keys == ["lab-logs"]' <<<"$lc" >/dev/null; then ok "logcollector: lab-logs is its only network"; else bad "logcollector: networks are not exactly [lab-logs]"; fi
  for p in /var/run/docker.sock /var/log/journal /run/log/journal /etc/machine-id /etc/alloy/config.alloy; do
    if jq -e --arg p "$p" '[.volumes[]? | select(.target == $p and .read_only == true)] | length == 1' <<<"$lc" >/dev/null; then
      ok "logcollector: $p mounted read-only"
    else bad "logcollector: $p not mounted read-only"; fi
  done
  if jq -e '[.volumes[]? | select(.type == "bind" and .read_only != true)] | length == 0' <<<"$lc" >/dev/null; then ok "logcollector: no writable bind mount"; else bad "logcollector: writable bind mount"; fi
  if jq -e '[.command[]? | select(. == "run")] | length == 1' <<<"$lc" >/dev/null && jq -e '(.user // "") != "" and (.user | startswith("0") | not)' <<<"$lc" >/dev/null; then
    ok "logcollector: runs as a non-root user"
  else bad "logcollector: no explicit non-root user"; fi
  if jq -e '(.environment // {}) | keys | map(select(test("PASS|SECRET|TOKEN"; "i"))) | length == 0' <<<"$lc" >/dev/null; then ok "logcollector: no credential in environment"; else bad "logcollector: credential-looking environment variable"; fi
  if jq -e '[.secrets[]? | select(.source == "logs_password")] | length == 1' <<<"$lc" >/dev/null; then ok "logcollector: password from the logs_password Docker secret"; else bad "logcollector: password not from the Docker secret"; fi
fi
# NFR-2: of the log services only the collector mounts the Docker socket (the store never does).
if jq -e '[.services.victorialogs.volumes[]? | select((.source // "") | test("docker.sock$"))] | length == 0' <<<"$cfg" >/dev/null; then
  ok "victorialogs does not mount the Docker socket"
else bad "victorialogs mounts the Docker socket"; fi

# No image anywhere without a tag/digest, and none using latest.
if jq -e '[.services[].image // empty | select(test(":latest($|@)") or ((split("/") | last) | test("[:@]") | not))] | length == 0' <<<"$cfg" >/dev/null; then
  ok "no unpinned/latest images in compose config"
else bad "compose config has an image without a tag or with :latest"; fi

# --- Repo hygiene (AC-12): credentials only as *.example ---
tracked=$(git ls-files)
if grep -qx 'infra/logs/secrets/logs_password.example' <<<"$tracked"; then ok "logs_password.example tracked"; else bad "logs_password.example not tracked"; fi
if grep '^infra/logs/secrets/' <<<"$tracked" | grep -qv '\.example$'; then bad "a non-example file under infra/logs/secrets is tracked"; else ok "only *.example tracked under infra/logs/secrets"; fi
if git check-ignore -q infra/logs/secrets/logs_password; then ok "infra/logs/secrets/logs_password is git-ignored"; else bad "logs_password is not git-ignored"; fi

exit "$fail"
