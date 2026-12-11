#!/usr/bin/env bash
# Spec 005 AC-6, AC-7, AC-14: the logs README has the seven required headings, names LOGS_RETENTION and
# states the disk bound. The path can be overridden for negative tests.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

README=${LOGS_README:-infra/logs/README.md}
fail=0

for h in "What is collected" "Searching and filtering" "Retention" "Disk usage" "Add or exclude a service" "Host logs" "Troubleshooting"; do
  if grep -Eq "^#{2,4} ${h}[[:space:]]*$" "$README"; then
    echo "ok   heading: $h"
  else
    echo "FAIL missing heading '$h' in $README"
    fail=1
  fi
done

if grep -q 'LOGS_RETENTION' "$README"; then echo "ok   README names LOGS_RETENTION"; else echo "FAIL README does not name LOGS_RETENTION"; fail=1; fi
if grep -Eq 'upper bound|Upper bound' "$README"; then echo "ok   README states the disk bound"; else echo "FAIL README does not state the disk bound"; fail=1; fi

exit "$fail"
