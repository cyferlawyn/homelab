#!/usr/bin/env bash
# Spec 003 smoke checks (AC-1, 2, 3, 5, 8, 12, 15). Expects the stack up and healthy
# (`docker compose up -d --wait`) after scripts/ci/bootstrap.sh (or ingress-render.sh + .env).
# Clients are throw-away containers on lab-dns that use the lab DNS (--dns $DNS_BIND_ADDR), have the
# lab root mounted read-only and never use -k. Certificate details are read with the host's openssl.
#
# Pinned client image (looked up 2026-12-09 with `docker pull curlimages/curl:8.20.0`):
#   curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

client_image=curlimages/curl:8.20.0@sha256:b3f1fb2a51d923260350d21b8654bbc607164a987e2f7c84a0ac199a67df812a
name=hello.lab.internal
unknown=unknown.lab.internal
root=$PWD/pki/certs/root_ca.crt
expected_body="hello from the lab ingress"

fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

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

dns=$(env_get DNS_BIND_ADDR)
dns=${dns:-127.0.0.1}
bind=$(env_get INGRESS_BIND_ADDR)
bind=${bind:-127.0.0.1}

# curl_client CACERT ARGS...: curl in a throw-away container on lab-dns, resolving via the lab DNS.
# The host loopback is not reachable from a container, so these checks need a LAN-style bind address.
curl_client() {
  local cacert=$1
  shift
  docker run --rm --network lab-dns --dns "$dns" --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 64m \
    -v "$cacert:/ca/root_ca.crt:ro" "$client_image" --cacert /ca/root_ca.crt "$@"
}

if [ "$bind" = 127.0.0.1 ] || [ "$dns" = 127.0.0.1 ]; then
  echo "ingress-smoke: INGRESS_BIND_ADDR and DNS_BIND_ADDR must be the host's LAN address (not loopback) so containers can reach them" >&2
  exit 1
fi

# Pull the client image up front so `docker run` does not print pull progress into a check's output.
docker pull -q "$client_image" >/dev/null

# wait_ingress: healthy within 120 s.
wait_healthy() {
  local s=""
  for _ in $(seq 1 60); do
    s=$(docker inspect -f '{{.State.Health.Status}}' ingress 2>/dev/null || true)
    [ "$s" = healthy ] && return 0
    sleep 2
  done
  return 1
}

# checks LABEL: the AC-1/2/3/5 assertions; run before and after a down/up cycle.
checks() {
  local label=$1 body code loc

  # AC-1: healthy ingress with a certificate from the lab CA
  if wait_healthy; then ok "$label AC-1 ingress healthy"; else bad "$label AC-1 ingress not healthy"; fi

  # AC-2: HTTPS answers 200 with the expected body, verified against the lab root only
  body=$(curl_client "$root" -sS --fail --max-time 20 "https://$name/" 2>&1 || true)
  if [ "$body" = "$expected_body" ]; then ok "$label AC-2 https://$name -> 200, body as expected, verified with the lab root"
  else bad "$label AC-2 https://$name: '${body}'"; fi

  # AC-3 / AC-12: the served certificate chains to the lab root, is issued by the lab intermediate
  # and is currently valid.
  if command -v openssl >/dev/null 2>&1; then
    local chain
    chain=$(echo | openssl s_client -connect "$bind:443" -servername "$name" -CAfile "$root" \
      -verify_return_error -verify_hostname "$name" 2>&1 || true)
    if printf '%s' "$chain" | grep -q 'Verify return code: 0 (ok)'; then ok "$label AC-3 s_client verifies the chain against the lab root"
    else bad "$label AC-3 s_client verification failed: $(printf '%s' "$chain" | grep -E 'Verify|error' | tr '\n' ' ')"; fi
    local cert issuer
    cert=$(echo | openssl s_client -connect "$bind:443" -servername "$name" 2>/dev/null | openssl x509 -noout -issuer -startdate -enddate 2>&1 || true)
    issuer=$(printf '%s\n' "$cert" | sed -n 's/^issuer=//p')
    # The chain check above ties the issuer to the lab root; this also rules out Caddy's own local CA.
    if [ -n "$issuer" ] && ! printf '%s' "$issuer" | grep -qi 'caddy'; then ok "$label AC-3 issued by the lab intermediate ($issuer)"
    else bad "$label AC-3 issuer is '${issuer}', want the lab intermediate"; fi
    if echo | openssl s_client -connect "$bind:443" -servername "$name" 2>/dev/null | openssl x509 -noout -checkend 60 >/dev/null 2>&1; then
      ok "$label AC-3 validity window: $(printf '%s' "$cert" | grep -E '^not' | tr '\n' ' ')"
    else bad "$label AC-3 certificate is expired or about to expire"; fi
  else
    bad "$label AC-3 openssl is not installed on this host"
  fi

  # AC-5: plain HTTP redirects to HTTPS
  code=$(curl_client "$root" -sS -o /dev/null --max-time 20 -w '%{http_code}' "http://$name/" 2>&1 || true)
  loc=$(curl_client "$root" -sS -o /dev/null --max-time 20 -w '%{redirect_url}' "http://$name/" 2>&1 || true)
  if [[ $code =~ ^3 ]] && [ "$loc" = "https://$name/" ]; then ok "$label AC-5 http:// -> $code Location: $loc"
  else bad "$label AC-5 http:// gave code '${code}' location '${loc}'"; fi
}

checks "initial"

# AC-8: an unknown name never reaches a backend. HTTPS: handshake fails. HTTP: no hello body.
# (The name is not in DNS, so the client pins it to the ingress with --connect-to.)
set +e
out=$(curl_client "$root" -sS --max-time 20 --connect-to "$unknown:443:$bind:443" "https://$unknown/" 2>&1)
rc=$?
set -e
if [ $rc -ne 0 ] && ! printf '%s' "$out" | grep -qF "$expected_body"; then ok "AC-8 https://$unknown fails (curl exit $rc)"
else bad "AC-8 https://$unknown did not fail (exit $rc): $out"; fi
set +e
out=$(curl_client "$root" -sS --max-time 20 --connect-to "$unknown:80:$bind:80" "http://$unknown/" 2>&1)
set -e
if ! printf '%s' "$out" | grep -qF "$expected_body"; then ok "AC-8 http://$unknown never returns the hello body"
else bad "AC-8 http://$unknown returned the hello body"; fi

# AC-15: requests show up in the logs.
ingress_logs=$(docker compose logs --no-color ingress 2>&1 || true)  # not piped into grep -q: SIGPIPE + pipefail made this flaky
if grep -q "$name" <<<"$ingress_logs"; then ok "AC-15 docker compose logs ingress contains $name"
else bad "AC-15 no $name entry in the ingress logs"; fi

# Negative test: a wrong CA file must make the verified request fail.
wrong=$(mktemp -d)
trap 'rm -rf "$wrong"' EXIT
# A syntactically valid but unrelated self-signed certificate (the lab intermediate would work as a
# partial-chain trust anchor, so it is not a valid "wrong" CA).
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
  -subj "/CN=unrelated-test-ca" -keyout "$wrong/wrong.key" -out "$wrong/wrong.crt" 2>/dev/null
set +e
curl_client "$wrong/wrong.crt" -sS -o /dev/null --max-time 20 "https://$name/" >/dev/null 2>&1
rc=$?
set -e
if [ $rc -ne 0 ]; then ok "negative test: a wrong --cacert makes the check fail (curl exit $rc)"
else bad "negative test: a wrong --cacert was accepted"; fi

# AC-12: after down/up, AC-1, 2, 3 and 5 hold again (certificates persist in the ingress-data volume).
if docker compose down >/dev/null 2>&1 && docker compose up -d --wait --wait-timeout 180 >/dev/null 2>&1; then
  checks "after down/up"
else bad "AC-12 docker compose down/up failed"; fi

# AC-6 / AC-7: add a route with config only. A temporary route file is added, scripts/ingress-reload.sh
# applies it while a request loop hits the existing route, and no container is recreated or restarted.
route_name=route-test.lab.internal
route_dir=infra/route-test
loop_out=$(mktemp)

# shellcheck disable=SC2329  # invoked through the EXIT trap below
cleanup_route() {
  rm -rf "$route_dir" "$loop_out"
  ./scripts/ingress-reload.sh >/dev/null 2>&1 || true
}
offline_files=(-p ingress-offline -f infra/ingress/compose.offline-test.yaml)
offline_net=ingress-offline-pki

# shellcheck disable=SC2329  # invoked through the EXIT trap below
cleanup_offline() {
  docker compose "${offline_files[@]}" down -v >/dev/null 2>&1 || true
  docker network disconnect "$offline_net" step-ca >/dev/null 2>&1 || true
  docker network rm "$offline_net" >/dev/null 2>&1 || true
}
trap 'rm -rf "$wrong"; cleanup_route; cleanup_offline' EXIT

# snapshot: "<name> <id> <startedAt>" for every container of the project.
snapshot() {
  docker compose ps -aq | while read -r c; do
    docker inspect -f '{{.Name}} {{.Id}} {{.State.StartedAt}}' "$c"
  done | sort
}

./scripts/dns-render.sh >/dev/null
before=$(snapshot)

mkdir -p "$route_dir"
cat >"$route_dir/ingress.caddy" <<'EOF'
# Temporary route for scripts/ingress-smoke.sh (removed again by the test).
route-test.lab.internal {
	import lab_tls
	respond "route-test ok" 200
}
EOF

# Background request loop against the existing route: a new TLS connection per request, ~40 s.
(docker run --rm --network lab-dns --dns "$dns" --read-only --cap-drop ALL \
  --security-opt no-new-privileges:true --memory 64m --entrypoint sh \
  -v "$root:/ca/root_ca.crt:ro" "$client_image" -c '
    ok=0; bad=0
    for _ in $(seq 1 160); do
      if curl -sS --fail --max-time 5 --cacert /ca/root_ca.crt -o /dev/null "https://'"$name"'/" 2>/dev/null; then
        ok=$((ok + 1)); else bad=$((bad + 1)); fi
      sleep 0.25
    done
    echo "ok=$ok bad=$bad"' >"$loop_out" 2>&1) &
loop_pid=$!
sleep 3

if ./scripts/ingress-reload.sh; then ok "AC-6 ingress-reload.sh added $route_name"
else bad "AC-6 ingress-reload.sh failed"; fi
if ./scripts/ingress-reload.sh >/dev/null 2>&1; then ok "AC-6 ingress-reload.sh is idempotent"
else bad "AC-6 second ingress-reload.sh run failed"; fi

# The new name gets its certificate from step-ca (http-01) within seconds; DNS reloads within ~5 s.
body=""
for _ in $(seq 1 30); do
  body=$(curl_client "$root" -sS --fail --max-time 10 "https://$route_name/" 2>&1 || true)
  [ "$body" = "route-test ok" ] && break
  sleep 2
done
if [ "$body" = "route-test ok" ]; then ok "AC-6 https://$route_name -> 200 over verified TLS"
else bad "AC-6 https://$route_name: '${body}'"; fi

wait "$loop_pid" || true
result=$(tail -n 1 "$loop_out")
if [ "$result" != "" ] && [[ $result =~ ^ok=[0-9]+\ bad=0$ ]] && [ "${result#ok=}" != "0 bad=0" ]; then
  ok "AC-6 zero failed requests against $name during the reload ($result)"
else bad "AC-6 request loop during the reload: '${result}'"; fi

after=$(snapshot)
if [ "$before" = "$after" ]; then ok "AC-6 container ids and start times unchanged"
else bad "AC-6 containers changed:"$'\n'"$(diff <(echo "$before") <(echo "$after") || true)"; fi

# AC-7: the change touched no tracked ingress configuration (the route file is the only new file).
changed=$(git status --porcelain -- infra/ingress ':!infra/ingress/rendered' | tr '\n' ' ')
if [ -z "$changed" ] && [ -z "$(git diff --name-only -- infra/ingress/Caddyfile)" ]; then
  ok "AC-7 route added without changing infra/ingress/Caddyfile or any tracked ingress file"
else bad "AC-7 tracked ingress files changed: $changed"; fi

# Remove the temporary route again; the name must stop being served.
rm -rf "$route_dir"
./scripts/ingress-reload.sh >/dev/null
set +e
curl_client "$root" -sS -o /dev/null --max-time 10 "https://$route_name/" >/dev/null 2>&1
rc=$?
set -e
if [ $rc -ne 0 ]; then ok "AC-6 removed route is no longer served (curl exit $rc)"
else bad "AC-6 $route_name still served after removal"; fi

# AC-11 / FR-10: the forward-auth demo route is denied by the stub, default routes are untouched.
auth_name=auth-demo.lab.internal
code=$(curl_client "$root" -sS -o /dev/null --max-time 20 -w '%{http_code}' "https://$auth_name/" 2>&1 || true)
if [ "$code" = 401 ]; then ok "AC-11 https://$auth_name -> 401 via forward_auth"
else bad "AC-11 https://$auth_name returned '${code}', want 401"; fi
body=$(curl_client "$root" -sS --fail --max-time 20 "https://$name/" 2>&1 || true)
if [ "$body" = "$expected_body" ]; then ok "AC-11 https://$name still returns 200 (no auth on default routes)"
else bad "AC-11 https://$name: '${body}'"; fi
if [ -z "$(docker port hello 2>/dev/null)" ]; then ok "AC-11 the auth stub exposes no host port (docker port hello is empty)"
else bad "AC-11 hello publishes a host port"; fi

# AC-10 / NFR-6: no internet needed. A throw-away ingress whose networks are all internal (no egress)
# gets a certificate from step-ca and serves the sample backend to a client on an internal network.
# (Production publishing needs a non-internal network, so this is the equivalent check.)
off_name=offline.lab.internal
docker network create --internal "$offline_net" >/dev/null
docker network connect --alias ca.lab.internal "$offline_net" step-ca
if docker compose "${offline_files[@]}" up -d --wait --wait-timeout 180 >/dev/null 2>&1; then
  ok "AC-10 offline ingress and backend healthy (certificate obtained from step-ca)"
else
  bad "AC-10 offline stack did not become healthy: $(docker compose "${offline_files[@]}" logs --no-color --tail=20 2>&1 | tr '\n' ' ')"
fi

# No attached network may have egress: every network of the offline ingress is internal.
egress=""
for n in $(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' ingress-offline 2>/dev/null); do
  [ "$(docker network inspect -f '{{.Internal}}' "$n")" = true ] || egress="$egress $n"
done
if [ -z "$egress" ]; then ok "AC-10 every network of the offline ingress is internal (no egress)"
else bad "AC-10 offline ingress has networks with egress:$egress"; fi

# The certificate on the offline ingress was issued by step-ca, not by Caddy's local CA.
# Client on the internal edge network, verification with the lab root only (no -k); the name resolves
# via the network alias of the throw-away edge network. -v prints the certificate's issuer.
off_client() {
  docker run --rm --network ingress-offline-edge --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --memory 64m -v "$root:/ca/root_ca.crt:ro" "$client_image" \
    --cacert /ca/root_ca.crt --fail --max-time 20 "$@" "https://$off_name/" 2>&1 || true
}
# Body and verbose output come from separate requests: the body has no trailing newline, so curl's
# trailing "* Connection ... left intact" line would otherwise be appended to it.
off_body=$(off_client -sS)
off_all=$(off_client -sSv -o /dev/null)
off_issuer=$(printf '%s\n' "$off_all" | sed -n 's/^\* *issuer: *//p' | head -n 1)
if [ "$off_body" = "$expected_body" ]; then ok "AC-10 https://$off_name -> 200 with --cacert on an internal-only network"
else bad "AC-10 https://$off_name: '${off_all}'"; fi
if [ -n "$off_issuer" ] && ! printf '%s' "$off_issuer" | grep -qi 'caddy'; then
  ok "AC-10 offline certificate issued by the lab CA ($off_issuer)"
else bad "AC-10 offline certificate issuer: '${off_issuer}'"; fi

cleanup_offline
if [ -z "$(docker ps -aq --filter name='^/(ingress-offline|hello-offline)$')" ] && ! docker network inspect "$offline_net" >/dev/null 2>&1; then
  ok "AC-10 throw-away containers and networks removed"
else bad "AC-10 offline leftovers remain"; fi

exit "$fail"
