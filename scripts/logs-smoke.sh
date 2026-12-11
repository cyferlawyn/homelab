#!/usr/bin/env bash
# Spec 005 smoke checks, split into independent parts under scripts/logs-smoke.d/ so a failed part can be rerun
# alone against the running stack (`docker compose up -d --wait` after scripts/ci/bootstrap.sh).
#
#   scripts/logs-smoke.sh               run every part, report all failures at the end
#   scripts/logs-smoke.sh search tls-auth   run only the named parts
#   scripts/logs-smoke.sh --list        list the parts and the ACs they cover
#
# Parts (in order; the destructive one is last):
#   search         AC-2, 3, 4, 8    marker, service/time filters, several services, recreated container
#   resilience     AC-9             collector and store restarts
#   tls-auth       AC-10, 11        lab CA certificate, no verification bypass, Basic Auth
#   network        AC-15            lab DNS name, internal-only client
#   host           AC-5             host journal entries (visible SKIP when the runner has no journal)
#   fresh-volumes  AC-13            wipe the log volumes, bootstrap, up, query
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

all_parts=(search resilience tls-auth network host fresh-volumes)

if [ "${1:-}" = "--list" ]; then
  sed -n 's/^#   \([a-z-]* *AC-.*\)$/\1/p' "$0"
  exit 0
fi

parts=("$@")
[ "${#parts[@]}" -gt 0 ] || parts=("${all_parts[@]}")

for p in "${parts[@]}"; do
  if [ ! -x "scripts/logs-smoke.d/$p.sh" ]; then
    echo "logs-smoke: unknown part '$p' (see: scripts/logs-smoke.sh --list)" >&2
    exit 2
  fi
done

failed=()
for p in "${parts[@]}"; do
  echo "::group::logs-smoke part $p"
  if ! "./scripts/logs-smoke.d/$p.sh"; then failed+=("$p"); fi
  echo "::endgroup::"
done

if [ "${#failed[@]}" -eq 0 ]; then
  echo "logs-smoke: all parts passed (${parts[*]})"
  exit 0
fi
echo "logs-smoke: FAILED parts: ${failed[*]}"
echo "logs-smoke: rerun only these: scripts/logs-smoke.sh ${failed[*]}"
exit 1
