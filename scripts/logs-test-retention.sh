#!/usr/bin/env bash
# Spec 005 AC-6 (nightly): proves the retention setting is enforced. Starts a throw-away VictoriaLogs
# with the shortest retention the image accepts (1d) on its own volume and internal network, pushes one
# entry older than that and one fresh entry, and asserts only the fresh one is returned. VictoriaLogs
# rejects entries older than -retentionPeriod at ingestion (and deletes expired partitions in the
# background), so enforcement is observable without waiting days. The lab stack is not touched.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

store_image=victoriametrics/victoria-logs:v1.55.0@sha256:7bec543b83cbff641e4b568c6f28d8e9cd779e4eab3add9f8806c32af23ea1e1
client_image=curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
suffix=$$
store=logs-retention-test-$suffix
net=logs-retention-test-$suffix
vol=logs-retention-test-$suffix

cleanup() {
  docker rm -f "$store" >/dev/null 2>&1 || true
  docker volume rm "$vol" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
}
trap cleanup EXIT

fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

docker pull -q "$client_image" >/dev/null
docker network create --internal "$net" >/dev/null
docker volume create "$vol" >/dev/null
docker run -d --name "$store" --network "$net" --read-only --cap-drop ALL \
  --security-opt no-new-privileges:true --memory 256m -v "$vol:/victoria-logs-data" \
  "$store_image" -storageDataPath=/victoria-logs-data -retentionPeriod=1d \
  -retention.maxDiskSpaceUsageBytes=1GiB >/dev/null

curl_store() {
  docker run --rm --network "$net" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 64m "$client_image" -s "$@"
}

for _ in $(seq 1 30); do
  if [ "$(curl_store -o /dev/null -w '%{http_code}' "http://$store:9428/health" || true)" = 200 ]; then break; fi
  sleep 1
done

old_ts=$(date -u -d '3 days ago' +%Y-%m-%dT%H:%M:%SZ)
new_ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
curl_store -X POST -H 'Content-Type: application/stream+json' \
  --data-binary "{\"_time\":\"$old_ts\",\"_msg\":\"RETENTION-OLD\",\"service\":\"retention\"}
{\"_time\":\"$new_ts\",\"_msg\":\"RETENTION-FRESH\",\"service\":\"retention\"}" \
  "http://$store:9428/insert/jsonline?_stream_fields=service&_time_field=_time&_msg_field=_msg" >/dev/null

query() {
  curl_store --data-urlencode "query=service:retention" --data-urlencode "start=7d" \
    "http://$store:9428/select/logsql/query"
}

# Bounded wait (<= 60 s) until the fresh entry is queryable, then assert on the old one.
result=""
for _ in $(seq 1 30); do
  result=$(query || true)
  if grep -q RETENTION-FRESH <<<"$result"; then break; fi
  sleep 2
done

if grep -q RETENTION-FRESH <<<"$result"; then ok "fresh entry returned"; else bad "fresh entry not returned"; fi
if grep -q RETENTION-OLD <<<"$result"; then bad "entry older than the retention (3d > 1d) was returned"; else ok "entry older than the retention not returned"; fi

cleanup
trap - EXIT
if docker ps -a --format '{{.Names}}' | grep -q "^$store$"; then bad "throw-away store left behind"; else ok "throw-away store, volume and network removed"; fi
exit "$fail"
