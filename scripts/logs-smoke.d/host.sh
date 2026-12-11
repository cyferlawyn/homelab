#!/usr/bin/env bash
# Spec 005 AC-5: host journal entries are collected and tagged source=host, container entries source=container.
# Needs `logger` and a systemd journal on the host that the runner can write. If either is missing the check is
# skipped with a visible notice (never a silent pass); the README's *Host logs* section has the manual steps.
# shellcheck source=scripts/logs-smoke.d/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

if ! command -v logger >/dev/null 2>&1 || ! command -v journalctl >/dev/null 2>&1; then
  echo "SKIP AC-5 host journal check: logger/journalctl not available on this host (manual check in infra/logs/README.md, Host logs)"
  finish
fi
hm="MARK-HOST-$(cat /proc/sys/kernel/random/uuid 2>/dev/null || date +%s%N)"
logger -t logs-smoke "$hm" || true
sleep 1
if ! journalctl -t logs-smoke --since "-2min" --no-pager 2>/dev/null | grep -q "$hm"; then
  echo "SKIP AC-5 host journal check: the host journal did not record the logger line (no readable journal on this runner; manual check in infra/logs/README.md, Host logs)"
  finish
fi
if out_host=$(poll "source:host \"$hm\"" "$poll_timeout"); then
  src=$(jq -r '.source' <<<"$(head -n 1 <<<"$out_host")" 2>/dev/null || true)
  if [ "$src" = host ]; then ok "AC-5 host marker $hm found with source=host"; else bad "AC-5 host marker has source='$src'"; fi
else bad "AC-5 host marker not found within ${poll_timeout}s"; fi

cm=$(new_mark)
emit "$cm"
if out=$(poll "\"$cm\"" "$poll_timeout"); then
  src=$(jq -r '.source' <<<"$(head -n 1 <<<"$out")" 2>/dev/null || true)
  if [ "$src" = container ]; then ok "AC-5 the container marker carries source=container"; else bad "AC-5 container marker has source='$src'"; fi
else bad "AC-5 container marker not found within ${poll_timeout}s"; fi

finish
