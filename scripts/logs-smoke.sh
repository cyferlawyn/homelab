#!/usr/bin/env bash
# Spec 005 smoke checks (AC-2, 3, 4, 5, 8, 9, 10, 11, 13, 15). Expects the stack up and healthy
# (`docker compose up -d --wait`) after scripts/ci/bootstrap.sh. Clients are throw-away containers on lab-dns
# that use the lab DNS (--dns $DNS_BIND_ADDR), verify against the lab root and never disable verification.
# The credential reaches a client only as a read-only netrc file in a private temp directory (never as an
# argument or environment variable). The marker emitter is infra/logs/compose.test.yaml (project logs-smoke).
#
# Pinned client image: same as scripts/ingress-smoke.sh.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

client_image=curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
busybox_image=busybox:1.38.0@sha256:a46257e06c82ad85242d0d38077d0a52d9896389ca60a1a59d3463db586e5fa4
name=logs.lab.internal
root=$PWD/pki/certs/root_ca.crt
test_compose=infra/logs/compose.test.yaml
poll_timeout=${LOGS_SMOKE_POLL_TIMEOUT:-60}

fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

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

dns=$(env_get DNS_BIND_ADDR)
dns=${dns:-127.0.0.1}
host_ip=$(env_get LAB_HOST_IPV4)
user=$(env_get LOGS_USER)
user=${user:-lab}
if [ "$dns" = 127.0.0.1 ]; then
  echo "logs-smoke: DNS_BIND_ADDR must be the host's LAN address (not loopback) so containers can reach it" >&2
  exit 1
fi
if [ ! -s infra/logs/secrets/logs_password ]; then
  echo "logs-smoke: infra/logs/secrets/logs_password missing (run scripts/logs-bootstrap.sh)" >&2
  exit 1
fi

tmp=$(mktemp -d)
chmod 700 "$tmp"
offline_net=logs-smoke-offline
lm() { MARK=${MARK:-unset} docker compose -f "$test_compose" -p logs-smoke "$@"; }

make_netrc() {
  umask 077
  printf 'machine %s login %s password %s\n' "$name" "$user" "$(cat infra/logs/secrets/logs_password)" >"$tmp/netrc"
  chmod 644 "$tmp/netrc" # readable by the client's unprivileged user; the directory stays 0700 on the host
}

# shellcheck disable=SC2329  # invoked through the EXIT trap
cleanup() {
  lm down -v >/dev/null 2>&1 || true
  docker network disconnect "$offline_net" ingress >/dev/null 2>&1 || true
  docker network rm "$offline_net" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT

# client NETWORK ARGS...: curl with the lab root, no credentials.
client() {
  local net=$1
  shift
  docker run --rm --network "$net" --dns "$dns" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 64m \
    -v "$root:/ca/root_ca.crt:ro" "$client_image" --cacert /ca/root_ca.crt "$@"
}
# authed ARGS...: the same with the netrc credential.
authed() {
  docker run --rm --network lab-dns --dns "$dns" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 64m \
    -v "$root:/ca/root_ca.crt:ro" -v "$tmp/netrc:/n/netrc:ro" "$client_image" \
    --cacert /ca/root_ca.crt --netrc-file /n/netrc "$@"
}

# query LOGSQL [EXTRA curl args]: matching log lines as JSON lines.
query() {
  local q=$1
  shift
  authed -sS --max-time 20 "https://$name/select/logsql/query" --data-urlencode "query=$q" -d limit=20 "$@" 2>/dev/null || true
}
# poll LOGSQL TIMEOUT: succeeds as soon as the query returns a line.
poll() {
  local q=$1 timeout=$2 end out
  end=$((SECONDS + timeout))
  while [ "$SECONDS" -lt "$end" ]; do
    out=$(query "$q")
    if [ -n "$out" ]; then
      printf '%s\n' "$out"
      return 0
    fi
    sleep 3
  done
  return 1
}
new_mark() { printf 'MARK-%s' "$(cat /proc/sys/kernel/random/uuid 2>/dev/null || date +%s%N)"; }
emit() { MARK=$1 lm up -d --force-recreate --wait logmark >/dev/null 2>&1; }


# ---- AC-5: host journal entries are collected and tagged source=host -----------------------------------
# Needs `logger` and a systemd journal on the host that the runner can write. If either is missing the check is
# skipped with a visible notice (never a silent pass); the README's *Host logs* section has the manual steps.
host_check() {
  local hm out_host src
  if ! command -v logger >/dev/null 2>&1 || ! command -v journalctl >/dev/null 2>&1; then
    echo "SKIP AC-5 host journal check: logger/journalctl not available on this host (manual check in infra/logs/README.md, Host logs)"
    return 0
  fi
  hm="MARK-HOST-$(cat /proc/sys/kernel/random/uuid 2>/dev/null || date +%s%N)"
  logger -t logs-smoke "$hm" || true
  sleep 1
  if ! journalctl -t logs-smoke --since "-2min" --no-pager 2>/dev/null | grep -q "$hm"; then
    echo "SKIP AC-5 host journal check: the host journal did not record the logger line (no readable journal on this runner; manual check in infra/logs/README.md, Host logs)"
    return 0
  fi
  if out_host=$(poll "source:host \"$hm\"" "$poll_timeout"); then
    src=$(jq -r '.source' <<<"$(head -n 1 <<<"$out_host")" 2>/dev/null || true)
    if [ "$src" = host ]; then ok "AC-5 host marker $hm found with source=host"; else bad "AC-5 host marker has source='$src'"; fi
  else bad "AC-5 host marker not found within ${poll_timeout}s"; fi
  src=$(jq -r '.source' <<<"$(head -n 1 <<<"$out")" 2>/dev/null || true)
  if [ "$src" = container ]; then ok "AC-5 the container marker carries source=container"; else bad "AC-5 container marker has source='$src'"; fi
}
docker pull -q "$client_image" >/dev/null
docker pull -q "$busybox_image" >/dev/null
make_netrc

# ---- AC-2: a marker printed by a sample service is findable within the poll window ------------------
m1=$(new_mark)
emit "$m1"
if out=$(poll "\"$m1\"" "$poll_timeout"); then ok "AC-2 marker $m1 found within ${poll_timeout}s"; else bad "AC-2 marker not found within ${poll_timeout}s"; out=""; fi
never="MARK-never-emitted-$(date +%s%N)"
if poll "\"$never\"" 6 >/dev/null; then bad "AC-2 a never-emitted marker was found"; else ok "AC-2 poll for a never-emitted marker times out"; fi

# ---- AC-3: filter by service and by time ---------------------------------------------------------------
if [ -n "$(query "service:logmark \"$m1\"")" ]; then ok "AC-3 service:logmark returns the marker"; else bad "AC-3 service:logmark does not return the marker"; fi
if [ -z "$(query "service:hello \"$m1\"")" ]; then ok "AC-3 service:hello does not return it"; else bad "AC-3 service:hello returned the marker"; fi
t=$(jq -r '._time' <<<"$(head -n 1 <<<"$out")" 2>/dev/null || true)
if [ -n "$t" ] && [ "$t" != null ]; then
  before=$(date -u -d "${t%%.*}Z - 1 hour" +%Y-%m-%dT%H:%M:%SZ)
  if [ -z "$(query "\"$m1\"" -d start=2020-01-01T00:00:00Z -d "end=$before")" ]; then ok "AC-3 a window ending before its _time returns nothing"; else bad "AC-3 window before the marker returned it"; fi
else bad "AC-3 could not read _time of the marker"; fi

# ---- AC-4: container logs of different services in one store ----------------------------------------
if [ -n "$(query 'service:step-ca')" ] || [ -n "$(query 'service:pki-sample')" ]; then ok "AC-4 step-ca/pki-sample lines are in the store"; else bad "AC-4 no step-ca or pki-sample lines"; fi
if [ -n "$(query 'service:logmark')" ]; then ok "AC-4 logmark lines are in the same store"; else bad "AC-4 no logmark lines"; fi

# ---- AC-8: a recreated container (new ID) is still collected; older lines remain ------------------------
m2=$(new_mark)
emit "$m2"
if poll "\"$m2\"" "$poll_timeout" >/dev/null; then ok "AC-8 marker from the recreated container found"; else bad "AC-8 marker from the recreated container not found"; fi
if [ -n "$(query "\"$m1\"")" ]; then ok "AC-8 the earlier marker is still queryable"; else bad "AC-8 the earlier marker disappeared"; fi

# ---- AC-9: nothing is lost while the collector or the store is down -------------------------------------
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

# ---- AC-10: TLS from the lab CA, verification never disabled -----------------------------------------
if authed -sS --max-time 20 -o /dev/null -w '%{http_code}' "https://$name/select/vmui/" 2>/dev/null | grep -qx 200; then ok "AC-10 curl --cacert succeeds"; else bad "AC-10 curl --cacert failed"; fi
if docker run --rm --network lab-dns --dns "$dns" --read-only --cap-drop ALL -v "$tmp/netrc:/n/netrc:ro" "$client_image" \
  --netrc-file /n/netrc -sS --max-time 20 -o /dev/null "https://$name/select/vmui/" >/dev/null 2>&1; then
  bad "AC-10 the same call without --cacert succeeded"
else ok "AC-10 without --cacert verification fails"; fi
# Assemble the patterns so this file does not match itself.
pat="(^|[[:space:]])(-""k|--insec""ure|--no-check-cert""ificate)([[:space:]]|\$)"
if grep -rEn --exclude=logs-smoke.sh -e "$pat" infra/logs scripts/logs-*.sh >/dev/null 2>&1; then
  bad "AC-10 certificate verification is disabled somewhere (grep hit)"
  grep -rEn --exclude=logs-smoke.sh -e "$pat" infra/logs scripts/logs-*.sh || true
else ok "AC-10 no verification-disabling flag in infra/logs or scripts/logs-*.sh"; fi

# ---- AC-11: Basic Auth on the API and the UI --------------------------------------------------------
for path in /select/vmui/ /select/logsql/query; do
  extra=(); [ "$path" = /select/logsql/query ] && extra=(--data-urlencode "query=*" -d limit=1)
  nocred=$(client lab-dns -sS --max-time 20 -o /dev/null -w '%{http_code}' "${extra[@]}" "https://$name$path" 2>/dev/null || true)
  withcred=$(authed -sS --max-time 20 -o /dev/null -w '%{http_code}' "${extra[@]}" "https://$name$path" 2>/dev/null || true)
  if [ "$nocred" = 401 ]; then ok "AC-11 $path without credentials -> 401"; else bad "AC-11 $path without credentials -> $nocred"; fi
  if [ "$withcred" = 200 ]; then ok "AC-11 $path with credentials -> 200"; else bad "AC-11 $path with credentials -> $withcred"; fi
done

# ---- AC-15: lab DNS name and an internal-only client network ------------------------------------------
resolved=$(docker run --rm --network lab-dns --read-only --cap-drop ALL "$busybox_image" nslookup "$name" "$dns" 2>/dev/null | awk '/^Address/ {a=$NF} END {print a}')
if [ -n "$host_ip" ] && [ "$resolved" = "$host_ip" ]; then ok "AC-15 $name resolves to LAB_HOST_IPV4 ($host_ip) via the lab DNS"; else bad "AC-15 $name resolved to '$resolved', expected '$host_ip'"; fi
docker network create --internal "$offline_net" >/dev/null
docker network connect --alias "$name" "$offline_net" ingress
code=$(docker run --rm --network "$offline_net" --read-only --cap-drop ALL --security-opt no-new-privileges:true \
  -v "$root:/ca/root_ca.crt:ro" -v "$tmp/netrc:/n/netrc:ro" "$client_image" \
  --cacert /ca/root_ca.crt --netrc-file /n/netrc -sS --max-time 20 -o /dev/null -w '%{http_code}' "https://$name/select/vmui/" 2>/dev/null || true)
if [ "$code" = 200 ]; then ok "AC-15 query works from an internal-only network (no internet)"; else bad "AC-15 internal-only client got '$code'"; fi
docker network disconnect "$offline_net" ingress >/dev/null 2>&1 || true
docker network rm "$offline_net" >/dev/null 2>&1 || true

host_check

# ---- AC-13: fresh log volumes, then bootstrap and up: the AC-2 query works with no manual step -----------
vols=$(docker inspect -f '{{range .Mounts}}{{if .Name}}{{.Name}} {{end}}{{end}}' victorialogs logcollector 2>/dev/null | tr -s ' \n' ' ')
docker compose rm -sf victorialogs logcollector >/dev/null 2>&1
# shellcheck disable=SC2086  # word splitting of the volume names is intended
[ -n "$vols" ] && docker volume rm $vols >/dev/null 2>&1
./scripts/logs-bootstrap.sh >/dev/null
docker compose up -d --wait --wait-timeout 180 victorialogs logcollector >/dev/null 2>&1 || true
m5=$(new_mark)
emit "$m5"
if poll "\"$m5\"" "$poll_timeout" >/dev/null; then ok "AC-13 after removing the log volumes, bootstrap and up the marker query works without manual steps"; else bad "AC-13 query does not work on fresh log volumes"; fi
if [ -z "$(query "\"$m1\"")" ]; then ok "AC-13 the volumes were really fresh (old marker gone)"; else bad "AC-13 old data still present"; fi

if [ "$fail" -eq 0 ]; then echo "logs-smoke: all checks passed"; else echo "logs-smoke: FAILED"; fi
exit "$fail"
