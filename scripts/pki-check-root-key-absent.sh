#!/usr/bin/env bash
# Spec 001 AC-7 / FR-6: after bootstrap the root private key must not exist on the CA host.
# Searches the working tree (incl. git-ignored files), tracked files, Docker volumes of this
# compose project and the filesystems of running containers for (a) the root key's PEM body and
# (b) any private key whose public key matches pki/certs/root_ca.crt. Also checks that the
# intermediate still verifies against the root.
#
# The root key itself is read from $PKI_OFFLINE_DIR/root_ca.key (outside the repo) only to learn
# what to look for; nothing is sent into containers (volumes/containers are streamed out as tar).
#
# Usage: pki-check-root-key-absent.sh [--self-test]
#   --self-test  negative test: plants a copy of the root key in the repo and expects failure.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
REPO_ROOT=$PWD

ROOT=pki/certs/root_ca.crt
INTER=pki/certs/intermediate_ca.crt
OFFLINE="${PKI_OFFLINE_DIR:-$HOME/lab-pki-offline}"
ROOT_KEY="$OFFLINE/root_ca.key"
ROOT_PW="$OFFLINE/root_ca_password"
PROJECT=${COMPOSE_PROJECT_NAME:-$(basename "$REPO_ROOT")}

for f in "$ROOT" "$INTER" "$ROOT_KEY"; do
  [ -f "$f" ] || { echo "error: $f not found; run scripts/pki-bootstrap.sh first (root key is needed as the search needle)" >&2; exit 2; }
done

work=$(mktemp -d)
planted=""
cleanup() {
  if [ -n "$planted" ]; then rm -f "$planted"; fi
  rm -rf "$work"
}
trap cleanup EXIT

pub_fp() { openssl pkey -pubin -outform der | sha256sum | cut -d' ' -f1; }
ROOT_PUB=$(openssl x509 -in "$ROOT" -noout -pubkey | pub_fp)

# Needles: the base64 body lines of the root key PEM (identical wherever the file was copied).
grep -v -e '^-----' -e '^[A-Za-z-]*:' -e '^$' "$ROOT_KEY" | head -n 5 > "$work/needles" || true
[ -s "$work/needles" ] || { echo "error: could not derive needles from $ROOT_KEY" >&2; exit 2; }

pwargs=()
if [ -f "$ROOT_PW" ]; then pwargs=(-passin "file:$ROOT_PW"); fi

hits=0
# scan_dir LABEL DIR
scan_dir() {
  local label=$1 dir=$2 f rel
  while IFS= read -r f; do
    rel=${f#"$dir"}
    echo "FOUND root key material ($label): $rel"
    hits=$((hits + 1))
  done < <(grep -rlF -f "$work/needles" "$dir" 2>/dev/null || true)
  while IFS= read -r f; do
    rel=${f#"$dir"}
    if [ "$(openssl pkey -in "$f" "${pwargs[@]}" -pubout 2>/dev/null | pub_fp 2>/dev/null || true)" = "$ROOT_PUB" ]; then
      echo "FOUND key matching root public key ($label): $rel"
      hits=$((hits + 1))
    fi
  done < <(grep -rlE -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$dir" 2>/dev/null || true)
}

run_checks() {
  hits=0
  local img vol d c m
  local -a excl
  echo "== working tree (including git-ignored files)"
  scan_dir "working tree" "$REPO_ROOT"

  echo "== tracked files"
  if git ls-files | grep -Ei '(^|/)root_ca(_key|\.key)' | grep -v '\.example$' | grep .; then
    echo "FOUND root key file name tracked"
    hits=$((hits + 1))
  fi

  echo "== Docker volumes of project '$PROJECT'"
  img=$(docker inspect -f '{{.Config.Image}}' step-ca 2>/dev/null || true)
  if [ -n "$img" ]; then
    while IFS= read -r vol; do
      [ -n "$vol" ] || continue
      d=$(mktemp -d -p "$work")
      # Read-only mount, no network, no env; the volume is streamed out as tar and scanned here.
      docker run --rm --network none --user 0:0 --cap-drop ALL --read-only \
        -v "$vol:/v:ro" --entrypoint tar "$img" -cf - -C /v . \
        | tar -xf - -C "$d" --no-same-owner --no-same-permissions 2>/dev/null || true
      scan_dir "volume $vol" "$d"
    done < <(docker volume ls -q --filter "label=com.docker.compose.project=$PROJECT")
  else
    echo "step-ca not running; cannot scan volumes" >&2
    hits=$((hits + 1))
  fi

  echo "== running containers"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    d=$(mktemp -d -p "$work")
    # Bind mounts are host paths (e.g. node-exporter's /:/host), not container filesystem: the
    # repo ones are covered by the working-tree scan, and following "/" would stream the host.
    excl=(--exclude=proc --exclude=sys --exclude=dev)
    while IFS= read -r m; do
      [ -n "$m" ] || continue
      excl+=("--exclude=${m#/}")
    done < <(docker inspect -f '{{range .Mounts}}{{if eq .Type "bind"}}{{.Destination}}{{"\n"}}{{end}}{{end}}' "$c")
    docker exec "$c" tar -cf - -C / "${excl[@]}" . 2>/dev/null \
      | tar -xf - -C "$d" --no-same-owner --no-same-permissions 2>/dev/null || true
    if [ -z "$(ls -A "$d")" ]; then
      echo "warn: could not read filesystem of container $c" >&2
    fi
    scan_dir "container $c" "$d"
  done < <(docker ps -q --filter "label=com.docker.compose.project=$PROJECT")

  echo "== intermediate verifies against root"
  if openssl verify -CAfile "$ROOT" "$INTER" >/dev/null; then
    echo "ok"
  else
    echo "FAIL intermediate does not verify"
    hits=$((hits + 1))
  fi
  [ "$hits" -eq 0 ]
}

if [ "${1:-}" = "--self-test" ]; then
  planted="$REPO_ROOT/pki/.negative-test-root.key"
  cp "$ROOT_KEY" "$planted"
  if (run_checks) >/dev/null 2>&1; then
    echo "FAIL self-test: planted root key was not detected" >&2
    exit 1
  fi
  echo "ok   self-test: planted root key detected (check exited non-zero)"
  exit 0
fi

if run_checks; then
  echo "ok   root key absent from working tree, tracked files, volumes and containers"
else
  echo "FAIL root key present on CA host" >&2
  exit 1
fi
