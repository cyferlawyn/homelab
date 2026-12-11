#!/usr/bin/env bash
# shellcheck disable=SC2329  # cleanup is called through the EXIT trap
# Spec 011 AC-9: the CA without its init container starts on a database volume made by the old version.
#
#   scripts/hygiene-test-upgrade.sh [same-volume] [legacy]     (no argument: both)
#
#   same-volume  the stack's real step-ca-db volume survives down/up (volumes kept): same CreatedAt,
#                healthy step-ca, a certificate issued before still verifies against the lab root.
#                Needs the stack up and healthy; never removes or recreates a volume.
#   legacy       a throw-away volume prepared exactly like the old step-ca-init did (empty volume of the
#                upstream image, chowned to step by a root one-shot with only CHOWN) is mounted into the
#                new image under the real hardening and step-ca becomes healthy on it. Isolated: own
#                volume, no network, the lab stack is untouched.
#
# Run by scripts/ci/nightly.sh. Safe on an existing lab (it never uses `down -v`).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

base_image=smallstep/step-ca:0.30.2@sha256:a2b17872915c193259b75a5474c398326f41bd199f0842093e52cf4182bc8270
new_image=homelab/step-ca:0.30.2
legacy_vol=hygiene-legacy-db-$$
legacy_ctr=hygiene-legacy-ca-$$
root=pki/certs/root_ca.crt
inter=pki/certs/intermediate_ca.crt
tmp=$(mktemp -d)

cleanup() {
  docker rm -f "$legacy_ctr" >/dev/null 2>&1 || true
  docker volume rm -f "$legacy_vol" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT

wait_healthy() {
  local ctr=$1 status
  for _ in $(seq 1 60); do
    status=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$ctr" 2>/dev/null || echo missing)
    [ "$status" = healthy ] && return 0
    sleep 3
  done
  return 1
}

part_same_volume() {
  local project vol before after leaf_host
  project=$(docker compose config --format json | jq -r '.name')
  vol=${project}_step-ca-db
  docker volume inspect "$vol" >/dev/null || { bad "AC-9 volume $vol does not exist (stack not up?)"; return; }
  before=$(docker volume inspect -f '{{.CreatedAt}}' "$vol")

  # A certificate issued by the running CA before the restart: the sample service's leaf.
  leaf_host=${SAMPLE_HOSTNAME:-sample.lab.internal}
  if ! openssl s_client -connect 127.0.0.1:8443 -servername "$leaf_host" </dev/null 2>/dev/null | openssl x509 >"$tmp/leaf.pem" || [ ! -s "$tmp/leaf.pem" ]; then
    bad "AC-9 could not fetch a leaf certificate issued before the restart"
    return
  fi
  if openssl verify -CAfile "$root" -untrusted "$inter" "$tmp/leaf.pem" >/dev/null; then
    ok "AC-9 leaf verifies before the restart"
  else
    bad "AC-9 leaf does not verify before the restart"
  fi

  docker compose down
  docker compose up -d --build --wait --wait-timeout 180

  after=$(docker volume inspect -f '{{.CreatedAt}}' "$vol")
  if [ "$before" = "$after" ]; then
    ok "AC-9 volume $vol kept (CreatedAt $after)"
  else
    bad "AC-9 volume $vol was recreated ($before -> $after)"
  fi
  if [ "$(docker inspect -f '{{.State.Health.Status}}' step-ca)" = healthy ]; then
    ok "AC-9 step-ca healthy on the existing volume"
  else
    bad "AC-9 step-ca not healthy on the existing volume"
  fi
  if openssl verify -CAfile "$root" -untrusted "$inter" "$tmp/leaf.pem" >/dev/null; then
    ok "AC-9 the leaf issued before still verifies"
  else
    bad "AC-9 the leaf issued before no longer verifies"
  fi
}

part_legacy() {
  docker image inspect "$new_image" >/dev/null 2>&1 || docker compose build step-ca
  docker volume create "$legacy_vol" >/dev/null
  # The old step-ca-init: root, only CHOWN, on an empty volume of the upstream image (root-owned there).
  docker run --rm --user 0:0 --cap-drop ALL --cap-add CHOWN --security-opt no-new-privileges:true \
    --network none --read-only --entrypoint chown -v "$legacy_vol:/home/step/db" "$base_image" -R step:step /home/step/db
  # The new image under the real hardening of infra/step-ca/compose.yaml.
  docker run -d --name "$legacy_ctr" --network none --read-only --cap-drop ALL --cap-add NET_BIND_SERVICE \
    --security-opt no-new-privileges:true --tmpfs /tmp \
    -v "$legacy_vol:/home/step/db" \
    -v "$PWD/pki/certs:/home/step/certs:ro" -v "$PWD/pki/config:/home/step/config:ro" \
    -v "$PWD/pki/secrets/ca_password:/run/secrets/ca_password:ro" \
    -v "$PWD/pki/secrets/intermediate_ca_key:/home/step/secrets/intermediate_ca_key:ro" \
    --health-cmd 'step ca health --ca-url https://localhost:9000 --root /home/step/certs/root_ca.crt' \
    --health-interval 3s --health-retries 20 \
    "$new_image" /usr/local/bin/step-ca --password-file /run/secrets/ca_password /home/step/config/ca.json >/dev/null
  if wait_healthy "$legacy_ctr"; then
    ok "AC-9 new step-ca image healthy on a volume prepared the old way"
  else
    bad "AC-9 new step-ca image not healthy on a volume prepared the old way"
    docker logs --tail 20 "$legacy_ctr" || true
  fi
}

parts=("$@")
[ "${#parts[@]}" -gt 0 ] || parts=(legacy same-volume)
for p in "${parts[@]}"; do
  case "$p" in
    same-volume) part_same_volume ;;
    legacy) part_legacy ;;
    *) echo "usage: $0 [same-volume] [legacy]" >&2; exit 2 ;;
  esac
done
exit "$fail"
