#!/usr/bin/env bash
# Spec 003 AC-14: the ingress README has the required headings and the coredns and step-ca READMEs
# link to it. Paths can be overridden for negative tests.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

README=${INGRESS_README:-infra/ingress/README.md}
DNS_README=${INGRESS_DNS_README:-infra/coredns/README.md}
CA_README=${INGRESS_CA_README:-infra/step-ca/README.md}
fail=0

for h in "Add a route" "Reload" "Bootstrap and trust" "Troubleshooting"; do
  if grep -Eq "^#{2,4} ${h}[[:space:]]*$" "$README"; then
    echo "ok   heading: $h"
  else
    echo "FAIL missing heading '$h' in $README"
    fail=1
  fi
done

for f in "$DNS_README" "$CA_README"; do
  if grep -Eq 'ingress/README\.md' "$f"; then
    echo "ok   $f links to infra/ingress/README.md"
  else
    echo "FAIL $f does not link to infra/ingress/README.md"
    fail=1
  fi
done

exit "$fail"
