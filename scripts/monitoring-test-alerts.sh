#!/usr/bin/env bash
# shellcheck disable=SC2329  # helpers are called indirectly through wait_until and the EXIT trap
# End-to-end alert tests (spec 004, AC-4, AC-5, AC-9, AC-10, AC-13, FR-7, FR-8).
#
#   scripts/monitoring-test-alerts.sh cert       lowered cert threshold -> CertificateExpiringSoon fires and is mailed (AC-4)
#   scripts/monitoring-test-alerts.sh down       stop hello -> ProbeFailed fires, is mailed, resolves after start (AC-5)
#   scripts/monitoring-test-alerts.sh discover   a throw-away infra/zz-monitoring-test/monitoring.yml becomes a target (AC-9)
#   scripts/monitoring-test-alerts.sh oneshot    a lab.oneshot service exiting 0 raises no ContainerDown, one exiting 1 does (spec 011, AC-4)
#   scripts/monitoring-test-alerts.sh self       stop node-exporter, then mailpit -> self-monitoring alerts fire (AC-13)
#   scripts/monitoring-test-alerts.sh all        every mode in turn
#
# Expects the stack up after scripts/ci/bootstrap.sh. Prometheus and the Mailpit API are queried through
# the ingress from a throw-away client on lab-dns that has the lab root mounted read-only (never -k), so
# nothing is published on the host. Thresholds are changed through the environment of
# scripts/monitoring-reload.sh (a render plus SIGHUP, no restart) and restored on exit.
# Pinned client image (same as scripts/monitoring-smoke.sh):
#   curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

client_image=curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
root=$PWD/pki/certs/root_ca.crt
prom=https://prometheus.lab.internal
mail=https://mailpit.lab.internal
eval_s=15

usage() {
  echo "usage: $0 cert|down|discover|oneshot|self|all" >&2
  exit 2
}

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
if [ "$dns" = 127.0.0.1 ]; then
  echo "monitoring-test-alerts: DNS_BIND_ADDR must be the host's LAN address (not loopback)" >&2
  exit 1
fi

curl_client() {
  docker run --rm --network lab-dns --dns "$dns" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 64m \
    -v "$root:/ca/root_ca.crt:ro" "$client_image" --cacert /ca/root_ca.crt "$@"
}

docker pull -q "$client_image" >/dev/null

# firing NAME [INSTANCE_REGEX]: number of alerts with that name in state firing.
firing() {
  curl_client -sS --fail --max-time 20 "$prom/api/v1/alerts" 2>/dev/null |
    jq -r --arg n "$1" --arg i "${2:-.*}" \
      '[.data.alerts[] | select(.labels.alertname == $n and .state == "firing" and (.labels.instance // "" | test($i)))] | length' \
      2>/dev/null || echo 0
}

# mails QUERY: number of Mailpit messages matching the search.
mails() {
  curl_client -sS --fail --max-time 20 -G --data-urlencode "query=$1" --data-urlencode limit=500 \
    "$mail/api/v1/search" 2>/dev/null | jq -r '.messages | length' 2>/dev/null || echo 0
}

# wait_until SECONDS CMD...: poll CMD every 5 s; prints the elapsed seconds on success.
wait_until() {
  local limit=$1 start now
  shift
  start=$(date +%s)
  while true; do
    if "$@"; then
      now=$(date +%s)
      WAITED=$((now - start))
      return 0
    fi
    now=$(date +%s)
    [ $((now - start)) -lt "$limit" ] || return 1
    sleep 5
  done
}

is_firing() { [ "$(firing "$@")" -ge 1 ] 2>/dev/null; }
is_clear() { [ "$(firing "$@")" -eq 0 ] 2>/dev/null; }
mails_above() { [ "$(mails "$1")" -gt "$2" ] 2>/dev/null; }

wait_healthy() {
  local c=$1 s=""
  for _ in $(seq 1 60); do
    s=$(docker inspect -f '{{.State.Health.Status}}' "$c" 2>/dev/null || true)
    [ "$s" = healthy ] && return 0
    sleep 2
  done
  return 1
}

reload_default() {
  ./scripts/monitoring-reload.sh >/dev/null
}

# Restore thresholds and the stack, whatever happened.
restore() {
  unset MON_CERT_WARN_DAYS MON_DOWN_FOR
  rm -rf infra/zz-monitoring-test
  docker compose -f infra/monitoring/compose.test.yaml -p mon-oneshot-test down >/dev/null 2>&1 || true
  reload_default || true
  for c in hello node-exporter mailpit; do
    if [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null || true)" != true ]; then
      docker compose start "$c" >/dev/null 2>&1 || true
    fi
  done
}
trap restore EXIT

# AC-4
test_cert() {
  local before warn
  warn=40
  before=$(mails CertificateExpiringSoon)
  MON_CERT_WARN_DAYS=$warn ./scripts/monitoring-reload.sh >/dev/null
  # The rendered rule now uses the lowered threshold (certificates of the lab are shorter-lived than that).
  if grep -q "< $warn \* 86400" infra/monitoring/rendered/rules/cert-expiry.rules.yml; then
    ok "AC-4 rendered rule uses MON_CERT_WARN_DAYS=$warn"
  else bad "AC-4 rendered rule does not use MON_CERT_WARN_DAYS=$warn"; fi
  if wait_until 240 is_firing CertificateExpiringSoon; then ok "AC-4 CertificateExpiringSoon firing after ${WAITED}s"
  else bad "AC-4 CertificateExpiringSoon did not fire"; fi
  if wait_until 240 mails_above CertificateExpiringSoon "$before"; then ok "AC-4 alert mail names CertificateExpiringSoon in Mailpit after ${WAITED}s"
  else bad "AC-4 no CertificateExpiringSoon mail in Mailpit"; fi
  reload_default
  if grep -q "< $warn \* 86400" infra/monitoring/rendered/rules/cert-expiry.rules.yml; then bad "AC-4 thresholds not restored"
  else ok "AC-4 thresholds restored"; fi
}

# AC-5
test_down() {
  local before_fire before_res limit
  before_fire=$(mails 'subject:FIRING subject:ProbeFailed')
  before_res=$(mails 'subject:RESOLVED subject:ProbeFailed')
  MON_DOWN_FOR=30s ./scripts/monitoring-reload.sh >/dev/null
  docker compose stop hello >/dev/null 2>&1 || bad "AC-5 could not stop hello"
  # configured time (30 s) + one evaluation interval, plus the scrape interval (the probe result is
  # only as fresh as the last scrape) and a margin for scheduling.
  limit=$((30 + eval_s + 15 + 30))
  if wait_until "$limit" is_firing ProbeFailed 'hello'; then ok "AC-5 ProbeFailed for hello firing after ${WAITED}s (limit ${limit}s)"
  else bad "AC-5 ProbeFailed for hello not firing within ${limit}s"; fi
  if wait_until 180 mails_above 'subject:FIRING subject:ProbeFailed' "$before_fire"; then ok "AC-5 firing mail delivered after ${WAITED}s"
  else bad "AC-5 no firing mail in Mailpit"; fi
  docker compose start hello >/dev/null 2>&1 || bad "AC-5 could not start hello"
  if wait_until 120 is_clear ProbeFailed 'hello'; then ok "AC-5 ProbeFailed for hello resolved after ${WAITED}s"
  else bad "AC-5 ProbeFailed for hello did not resolve"; fi
  if wait_until 240 mails_above 'subject:RESOLVED subject:ProbeFailed' "$before_res"; then ok "AC-5 resolved mail delivered after ${WAITED}s"
  else bad "AC-5 no resolved mail in Mailpit"; fi
  wait_healthy hello || bad "AC-5 hello not healthy again"
  reload_default
}

# AC-9
test_discover() {
  local dir=infra/zz-monitoring-test tracked_before
  tracked_before=$(git diff --name-only | sort)
  mkdir -p "$dir"
  cat >"$dir/monitoring.yml" <<'EOF'
# Throw-away scrape config created by scripts/monitoring-test-alerts.sh discover.
scrape_configs:
  - job_name: zz-monitoring-test
    static_configs:
      - targets: ["localhost:9090"]
EOF
  ./scripts/monitoring-reload.sh >/dev/null
  has_target() {
    curl_client -sS --fail --max-time 20 "$prom/api/v1/targets" 2>/dev/null |
      jq -e '[.data.activeTargets[] | select(.scrapePool == "zz-monitoring-test" and .health == "up")] | length >= 1' >/dev/null 2>&1
  }
  if wait_until 120 has_target; then ok "AC-9 zz-monitoring-test is an up target after ${WAITED}s"
  else bad "AC-9 zz-monitoring-test did not become a target"; fi
  if git diff --quiet -- infra/monitoring/prometheus.yml infra/monitoring/compose.yaml compose.yaml; then
    ok "AC-9 no central list or infra/monitoring/prometheus.yml was edited"
  else bad "AC-9 a central file changed"; fi
  if [ "$(git diff --name-only | sort)" = "$tracked_before" ]; then ok "AC-9 git diff shows no tracked file touched by the new service"
  else bad "AC-9 git diff changed: $(git diff --name-only | tr '\n' ' ')"; fi
  rm -rf "$dir"
  reload_default
  gone() { ! has_target; }
  if wait_until 120 gone; then ok "AC-9 target removed again after cleanup"
  else bad "AC-9 target still present after cleanup"; fi
}

# AC-13
test_self() {
  MON_DOWN_FOR=30s ./scripts/monitoring-reload.sh >/dev/null
  docker compose stop node-exporter >/dev/null 2>&1 || bad "AC-13 could not stop node-exporter"
  if wait_until 120 is_firing MonitoringComponentDown 'node'; then ok "AC-13 MonitoringComponentDown for node-exporter firing after ${WAITED}s"
  else bad "AC-13 MonitoringComponentDown did not fire for node-exporter"; fi
  docker compose start node-exporter >/dev/null 2>&1 || bad "AC-13 could not start node-exporter"
  wait_healthy node-exporter || bad "AC-13 node-exporter not healthy again"
  if wait_until 120 is_clear MonitoringComponentDown 'node'; then ok "AC-13 node-exporter alert cleared after ${WAITED}s"
  else bad "AC-13 node-exporter alert did not clear"; fi

  # Broken delivery: with Mailpit stopped, Alertmanager cannot send the MonitoringComponentDown mail.
  docker compose stop mailpit >/dev/null 2>&1 || bad "AC-13 could not stop mailpit"
  if wait_until 360 is_firing AlertDeliveryFailing; then ok "AC-13 AlertDeliveryFailing firing after ${WAITED}s"
  else bad "AC-13 AlertDeliveryFailing did not fire"; fi
  docker compose start mailpit >/dev/null 2>&1 || bad "AC-13 could not start mailpit"
  wait_healthy mailpit || bad "AC-13 mailpit not healthy again"
  reload_default
}

# service_alert_state SERVICE: firing | pending | none for ContainerDown of that Compose service.
service_alert_state() {
  curl_client -sS --fail --max-time 20 "$prom/api/v1/alerts" 2>/dev/null |
    jq -r --arg s "$1" \
      '[.data.alerts[] | select(.labels.alertname == "ContainerDown" and .labels.com_docker_compose_service == $s) | .state] | (if index("firing") then "firing" elif length > 0 then "pending" else "none" end)' \
      2>/dev/null || echo none
}
svc_firing() { [ "$(service_alert_state "$1")" = firing ]; }

# series_count QUERY: number of series a PromQL query returns.
series_count() {
  curl_client -sS --fail --max-time 20 -G --data-urlencode "query=$1" "$prom/api/v1/query" 2>/dev/null |
    jq -r '.data.result | length' 2>/dev/null || echo 0
}
has_series() { [ "$(series_count "$1")" -ge 1 ] 2>/dev/null; }

# AC-4 (spec 011): the declared one-shots exit at once; exit 0 must stay quiet, exit 1 must alert.
test_oneshot() {
  local project=mon-oneshot-test limit
  MON_DOWN_FOR=30s ./scripts/monitoring-reload.sh >/dev/null
  docker compose -f infra/monitoring/compose.test.yaml -p "$project" up -d >/dev/null 2>&1 || bad "AC-4 could not start the throw-away one-shots"
  # The label must reach Prometheus (Telegraf docker_label_include), otherwise nothing below means anything.
  limit=120
  if wait_until "$limit" has_series 'docker_container_status_exitcode{lab_oneshot="true",com_docker_compose_service="oneshot-fail"}'; then
    ok "AC-4 lab_oneshot label and exit code of oneshot-fail reach Prometheus after ${WAITED}s"
  else bad "AC-4 lab_oneshot label did not reach Prometheus within ${limit}s (is Telegraf running the current telegraf.conf?)"; fi
  limit=$((30 + eval_s + 15 + 60))
  if wait_until "$limit" svc_firing oneshot-fail; then ok "AC-4 ContainerDown for the failed one-shot fires after ${WAITED}s (limit ${limit}s)"
  else bad "AC-4 ContainerDown for oneshot-fail did not fire within ${limit}s"; fi
  # Both exited at the same moment, so by now oneshot-ok would have fired too if it were not exempt.
  if [ "$(service_alert_state oneshot-ok)" = none ]; then ok "AC-4 no ContainerDown (not even pending) for the one-shot that exited 0"
  else bad "AC-4 ContainerDown is $(service_alert_state oneshot-ok) for the one-shot that exited 0"; fi
  docker compose -f infra/monitoring/compose.test.yaml -p "$project" down >/dev/null 2>&1 || bad "AC-4 could not remove the one-shots"
  # A removed one-shot leaves no exit code behind, so the alert for it ends.
  if wait_until 240 eval_not_firing_svc oneshot-fail; then ok "AC-4 ContainerDown for oneshot-fail ended after the one-shot was removed (${WAITED}s)"
  else bad "AC-4 ContainerDown for oneshot-fail still firing after removal"; fi
  reload_default
}
eval_not_firing_svc() { ! svc_firing "$1"; }

mode=${1:-}
case $mode in
  cert) test_cert ;;
  down) test_down ;;
  discover) test_discover ;;
  oneshot) test_oneshot ;;
  self) test_self ;;
  all)
    test_cert
    test_down
    test_discover
    test_oneshot
    test_self
    ;;
  *) usage ;;
esac

exit "$fail"
