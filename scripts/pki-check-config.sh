#!/usr/bin/env bash
# Spec 001 / AC-11: every long-running service needs a healthcheck, restart policy,
# logging config and an image pinned by digest. One-shot services (restart "no") are
# exempt from the healthcheck requirement only.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

cfg=$(docker compose config --format json)
fail=0
while IFS= read -r svc; do
  q() { jq -r --arg s "$svc" ".services[\$s] | $1" <<<"$cfg"; }
  image=$(q '.image // ""')
  restart=$(q '.restart // ""')
  logdriver=$(q '.logging.driver // ""')
  health=$(q '.healthcheck.test // "" | tostring')
  build_ctx=$(q '.build.context // ""')
  if [ -n "$build_ctx" ]; then
    # Locally built image: it has no registry digest, so every base image in its
    # Dockerfile (FROM lines, excluding references to earlier stages) must be pinned.
    dockerfile="$build_ctx/$(q '.build.dockerfile // "Dockerfile"')"
    stages=" "
    while read -r _ ref _ stage; do
      case "$ref" in --*) continue ;; esac
      case "$ref" in
        *@sha256:*) ;;
        *)
          case "$stages" in
            *" $ref "*) ;;
            *) echo "FAIL $svc: Dockerfile base image not pinned by @sha256 ($ref)"; fail=1 ;;
          esac ;;
      esac
      [ -z "$stage" ] || stages="$stages$stage "
    done < <(grep -iE '^FROM[[:space:]]' "$dockerfile")
  else
    case "$image" in
      *@sha256:*) ;;
      *) echo "FAIL $svc: image not pinned by @sha256 ($image)"; fail=1 ;;
    esac
  fi
  [ -n "$restart" ] || { echo "FAIL $svc: no restart policy"; fail=1; }
  [ -n "$logdriver" ] || { echo "FAIL $svc: no logging config"; fail=1; }
  if [ "$restart" != "no" ] && [ -z "$health" ]; then
    echo "FAIL $svc: no healthcheck"
    fail=1
  fi
done < <(jq -r '.services | keys[]' <<<"$cfg")

if [ "$fail" -eq 0 ]; then echo "pki-check-config: OK"; fi
exit "$fail"
