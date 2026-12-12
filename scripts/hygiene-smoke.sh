#!/usr/bin/env bash
# shellcheck disable=SC2329  # part_* are called indirectly by name
# Spec 011 smoke checks: a healthy lab stays clean (AC-6, AC-7, AC-8, AC-10).
#
#   scripts/hygiene-smoke.sh [exited] [hardening] [quiet] [restart]     (no argument: every part)
#
#   exited     no stopped container of the Compose project after `up -d --wait` (AC-6)
#   hardening  step-ca stays non-root, read-only, cap_drop ALL; no privileged container and no Docker
#              socket mount except the documented read-only exceptions in the whole project (AC-10)
#   quiet      after the configured alert delays only Watchdog is firing (AC-7); QUIET_IGNORE="Name ..." skips
#              alerts that report a real host condition (for example DiskUsageHigh on a full disk) in local runs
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

# Plain KEY=VALUE lookup: environment first, then .env (never sourced).
env_get() {
  local key=$1 val=""
  if [ -n "${!key+x}" ]; then
    printf '%s' "${!key}"
    return
  fi
  if [ -f .env ]; then
    val=$(grep -E "^${key}=" .env | tail -n 1 | cut -d= -f2- || true)
    val=${val%\"}
    val=${val#\"}
  fi
  printf '%s' "$val"
}

# seconds 2m | 30s | 1h -> number of seconds
seconds() {
  local v=$1
  case "$v" in
    *h) echo $(( ${v%h} * 3600 )) ;;
    *m) echo $(( ${v%m} * 60 )) ;;
    *s) echo "${v%s}" ;;
    *) echo "$v" ;;
  esac
}

part_quiet() {
  local client_image=curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
  local root=$PWD/pki/certs/root_ca.crt prom=https://prometheus.lab.internal
  local dns down_for eval_i wait_s alerts firing ignore extra n
  dns=$(env_get DNS_BIND_ADDR)
  dns=${dns:-127.0.0.1}
  if [ "$dns" = 127.0.0.1 ]; then
    echo "hygiene-smoke: DNS_BIND_ADDR must be the host's LAN address (not loopback) for the quiet part" >&2
    bad "AC-7 cannot query Prometheus with the loopback DNS address"
    return
  fi
  down_for=$(seconds "$(env_get MON_DOWN_FOR)")
  [ "$down_for" -gt 0 ] 2>/dev/null || down_for=120
  eval_i=$(seconds "$(env_get MON_EVAL_INTERVAL)")
  [ "$eval_i" -gt 0 ] 2>/dev/null || eval_i=15
  # The configured delay (MON_DOWN_FOR), the longest `for` of the certificate alerts (1m) and two evaluations.
  wait_s=$(( down_for + 60 + 2 * eval_i ))
  echo "hygiene-smoke: waiting ${wait_s}s for alert delays (MON_DOWN_FOR=${down_for}s, 1m, 2 x ${eval_i}s)"
  sleep "$wait_s"
  docker pull -q "$client_image" >/dev/null
  alerts=$(docker run --rm --network lab-dns --dns "$dns" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 64m -v "$root:/ca/root_ca.crt:ro" \
    "$client_image" -sS --fail --max-time 20 --cacert /ca/root_ca.crt "$prom/api/v1/alerts") \
    || { bad "AC-7 could not query $prom/api/v1/alerts"; return; }
  ignore=$(env_get QUIET_IGNORE)
  firing=$(jq -r --arg ig " $ignore " '.data.alerts[] | select(.state == "firing" or .state == "pending") | select(. as $a | ($ig | contains(" " + $a.labels.alertname + " ")) | not) | "\(.state) \(.labels.alertname) \(.labels.instance // .labels.com_docker_compose_service // "")"' <<<"$alerts" | sort)
  extra=$(grep -v ' Watchdog' <<<"$firing" || true)
  n=$(grep -c ' Watchdog' <<<"$firing" || true)
  if [ -z "$extra" ] && [ "$n" -ge 1 ]; then
    ok "AC-7 only Watchdog is firing${ignore:+ (ignored: $ignore)}"
  else
    bad "AC-7 unexpected alerts on a healthy lab (Watchdog firing: $n): ${extra:-none}"
  fi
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
[ "${#parts[@]}" -gt 0 ] || parts=(exited hardening quiet restart)
for p in "${parts[@]}"; do
  case "$p" in
    exited | hardening | quiet | restart) "part_$p" ;;
    *) echo "usage: $0 [exited] [hardening] [quiet] [restart]" >&2; exit 2 ;;
  esac
done
exit "$fail"
