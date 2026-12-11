#!/usr/bin/env bash
# shellcheck disable=SC2329  # part_* are called indirectly by name
# Spec 011 smoke checks: a healthy lab stays clean (AC-6, AC-8, AC-10; AC-7 is added by T3).
#
#   scripts/hygiene-smoke.sh [exited] [hardening] [restart]     (no argument: every part)
#
#   exited     no stopped container of the Compose project after `up -d --wait` (AC-6)
#   hardening  step-ca stays non-root, read-only, cap_drop ALL; no privileged container and no Docker
#              socket mount except the documented read-only exceptions in the whole project (AC-10)
#   restart    `down` then `up -d --wait`, then scripts/pki-smoke.sh incl. its persistence check (AC-8)
#
# Expects the stack up and healthy after scripts/ci/bootstrap.sh. The restart part keeps volumes.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

# Services that may mount the Docker socket (read-only), documented in specs 004 and 005.
socket_exceptions=" telegraf logcollector "

project=$(docker compose config --format json | jq -r '.name')
[ -n "$project" ] || { echo "hygiene-smoke: cannot determine the Compose project name" >&2; exit 1; }

part_exited() {
  local exited
  exited=$(docker ps -a --filter "label=com.docker.compose.project=$project" --filter status=exited \
    --filter status=dead --filter status=created --format '{{.Names}} ({{.Status}})')
  if [ -z "$exited" ]; then
    ok "AC-6 no stopped container of project $project"
  else
    bad "AC-6 stopped containers left behind: $exited"
  fi
}

part_hardening() {
  local user ro priv caps ids c name svc rw
  user=$(docker inspect -f '{{.Config.User}}' step-ca)
  case "$user" in
    "" | 0 | 0:* | root | root:*) bad "AC-10 step-ca runs as root (User='$user')" ;;
    *) ok "AC-10 step-ca runs as '$user'" ;;
  esac
  ro=$(docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' step-ca)
  if [ "$ro" = true ]; then ok "AC-10 step-ca root filesystem is read-only"; else bad "AC-10 step-ca root filesystem is writable"; fi
  caps=$(docker inspect -f '{{range .HostConfig.CapDrop}}{{.}} {{end}}' step-ca)
  case " $caps " in
    *" ALL "*) ok "AC-10 step-ca drops ALL capabilities" ;;
    *) bad "AC-10 step-ca does not drop ALL capabilities (CapDrop: $caps)" ;;
  esac
  # The id of the user the process really runs as (not only the configured name).
  ids=$(docker exec step-ca id -u)
  if [ "$ids" != 0 ]; then ok "AC-10 step-ca process uid is $ids"; else bad "AC-10 step-ca process runs as uid 0"; fi

  while IFS= read -r c; do
    [ -n "$c" ] || continue
    name=$(docker inspect -f '{{.Name}}' "$c")
    name=${name#/}
    svc=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$c")
    priv=$(docker inspect -f '{{.HostConfig.Privileged}}' "$c")
    [ "$priv" = false ] || bad "AC-10 $name is privileged"
    # Every mount whose source is the Docker socket must be read-only and belong to an exception.
    while IFS= read -r rw; do
      [ -n "$rw" ] || continue
      case "$socket_exceptions" in
        *" $svc "*) [ "$rw" = false ] || bad "AC-10 $name mounts the Docker socket read-write" ;;
        *) bad "AC-10 $name mounts the Docker socket (not a documented exception)" ;;
      esac
    done < <(docker inspect -f '{{range .Mounts}}{{if eq .Source "/var/run/docker.sock"}}{{.RW}}{{"\n"}}{{end}}{{end}}' "$c")
  done < <(docker ps -aq --filter "label=com.docker.compose.project=$project")
  if [ "$fail" -eq 0 ]; then ok "AC-10 no privileged container, Docker socket only read-only in documented services"; fi
}

part_restart() {
  docker compose down
  docker compose up -d --wait --wait-timeout 180
  if ./scripts/pki-smoke.sh; then
    ok "AC-8 stack restarted, pki-smoke and its persistence check pass"
  else
    bad "AC-8 pki-smoke failed after restart"
  fi
}

parts=("$@")
[ "${#parts[@]}" -gt 0 ] || parts=(exited hardening restart)
for p in "${parts[@]}"; do
  case "$p" in
    exited | hardening | restart) "part_$p" ;;
    *) echo "usage: $0 [exited] [hardening] [restart]" >&2; exit 2 ;;
  esac
done
exit "$fail"
