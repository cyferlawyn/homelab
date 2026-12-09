#!/usr/bin/env bash
# Spec 002 AC-7 / AC-11: the coredns README has the required headings and the step-ca
# trust-install docs link to it. Paths can be overridden for negative tests.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

README=${DNS_README:-infra/coredns/README.md}
CA_README=${DNS_CA_README:-infra/step-ca/README.md}
fail=0

for h in "Adding a name" "Client and router setup" "Port 53 coexistence" "Troubleshooting"; do
  if grep -Eq "^#{2,4} ${h}[[:space:]]*$" "$README"; then
    echo "ok   heading: $h"
  else
    echo "FAIL missing heading '$h' in $README"
    fail=1
  fi
done

if grep -Eq 'coredns/README\.md' "$CA_README"; then
  echo "ok   $CA_README links to infra/coredns/README.md"
else
  echo "FAIL $CA_README does not link to infra/coredns/README.md"
  fail=1
fi

exit "$fail"
