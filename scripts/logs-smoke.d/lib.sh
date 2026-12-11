# shellcheck shell=bash
# shellcheck disable=SC2034  # poll_timeout, host_ip, ... are used by the parts that source this file
# Shared helpers for the parts of scripts/logs-smoke.sh (sourced, never run directly).
# Clients are throw-away containers on lab-dns that use the lab DNS (--dns $DNS_BIND_ADDR), verify against the
# lab root and never disable verification. The credential reaches a client only as a read-only netrc file in a
# private temp directory (never as an argument or environment variable). The marker emitter is
# infra/logs/compose.test.yaml (project logs-smoke).
#
# Pinned client image: same as scripts/ingress-smoke.sh.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

part_name=$(basename "${BASH_SOURCE[1]}" .sh)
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
lm() { MARK=${MARK:-unset} docker compose -f "$test_compose" -p logs-smoke "$@"; }

# Parts register extra cleanup commands here; they run on exit together with the common cleanup.
extra_cleanup=()
# shellcheck disable=SC2329  # invoked through the EXIT trap
cleanup() {
  local c
  for c in "${extra_cleanup[@]}"; do eval "$c" >/dev/null 2>&1 || true; done
  lm down -v >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT

umask 077
printf 'machine %s login %s password %s\n' "$name" "$user" "$(cat infra/logs/secrets/logs_password)" >"$tmp/netrc"
chmod 644 "$tmp/netrc" # readable by the client's unprivileged user; the directory stays 0700 on the host

# Pull only what is missing, so a rerun of one part does not wait for the registry.
for img in "$client_image" "$busybox_image"; do
  docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img" >/dev/null
done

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

# finish: print the part's verdict and exit with it (call as the last line of a part).
finish() {
  if [ "$fail" -eq 0 ]; then
    echo "logs-smoke part '$part_name': passed"
  else
    echo "logs-smoke part '$part_name': FAILED (rerun alone: scripts/logs-smoke.sh $part_name)"
  fi
  exit "$fail"
}
