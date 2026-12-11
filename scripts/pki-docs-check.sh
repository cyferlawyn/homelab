#!/usr/bin/env bash
# Spec 001 AC-8: (1) the step-ca README has a trust-install heading for each platform, and
# (2) the documented root export command (run against the running stack) yields exactly
# pki/certs/root_ca.crt. Expects the stack to be up (`docker compose up -d --wait`).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

README=infra/step-ca/README.md
ROOT=pki/certs/root_ca.crt
fail=0

for h in Linux macOS Windows iOS Android Firefox Containers "Database volume"; do
  if grep -Eq "^#{2,4} ${h}[[:space:]]*$" "$README"; then
    echo "ok   heading: $h"
  else
    echo "FAIL missing heading '$h' in $README"
    fail=1
  fi
done

# The command below must stay identical to the one documented under "Export the root certificate".
exported=$(docker compose exec -T step-ca sh -c 'step ca root /tmp/root_ca.crt --force --ca-url https://localhost:9000 --fingerprint "$(step certificate fingerprint /home/step/certs/root_ca.crt)" >/dev/null && cat /tmp/root_ca.crt') || exported=""
if [ -n "$exported" ] && [ "$exported" = "$(cat "$ROOT")" ]; then
  echo "ok   exported root equals $ROOT"
else
  echo "FAIL exported root differs from $ROOT"
  fail=1
fi

# shellcheck disable=SC2016  # the $(...) must stay literal: it is searched for in the README
if ! grep -qF -- 'step ca root /tmp/root_ca.crt --force --ca-url https://localhost:9000 --fingerprint "$(step certificate fingerprint /home/step/certs/root_ca.crt)"' "$README"; then
  echo "FAIL README export command differs from the one tested here"
  fail=1
fi

exit "$fail"
