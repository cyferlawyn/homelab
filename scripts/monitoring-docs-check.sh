#!/usr/bin/env bash
# Spec 004 AC-8, AC-18: the monitoring README has a section for each FR-14 topic and states the retention knob
# and the storage ceiling. README path can be overridden for negative tests.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

README=${MONITORING_README:-infra/monitoring/README.md}
fail=0

for h in "What is collected" "Add a service" "Alert rules and thresholds" "Self-renewed certificates" "One-shot services" "Retention" "Alert channel" "Tests" "Troubleshooting"; do
  if grep -Eq "^#{2,4} ${h}[[:space:]]*$" "$README"; then
    echo "ok   heading: $h"
  else
    echo "FAIL missing heading '$h' in $README"
    fail=1
  fi
done

if grep -q 'METRICS_RETENTION_DAYS' "$README"; then
  echo "ok   names METRICS_RETENTION_DAYS"
else
  echo "FAIL $README does not name METRICS_RETENTION_DAYS"
  fail=1
fi
if grep -Eq '10 ?GB' "$README"; then
  echo "ok   states the 10GB ceiling"
else
  echo "FAIL $README does not state the 10GB size ceiling"
  fail=1
fi

exit "$fail"
