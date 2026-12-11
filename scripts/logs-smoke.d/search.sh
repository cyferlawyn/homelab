#!/usr/bin/env bash
# Spec 005 AC-2, 3, 4, 8: marker found, filtered by service and time, several services in one store,
# recreated container still collected.
# shellcheck source=scripts/logs-smoke.d/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# ---- AC-2: a marker printed by a sample service is findable within the poll window ------------------
m1=$(new_mark)
emit "$m1"
if out=$(poll "\"$m1\"" "$poll_timeout"); then ok "AC-2 marker $m1 found within ${poll_timeout}s"; else bad "AC-2 marker not found within ${poll_timeout}s"; out=""; fi
never="MARK-never-emitted-$(date +%s%N)"
if poll "\"$never\"" 6 >/dev/null; then bad "AC-2 a never-emitted marker was found"; else ok "AC-2 poll for a never-emitted marker times out"; fi

# ---- AC-3: filter by service and by time ---------------------------------------------------------------
if [ -n "$(query "service:logmark \"$m1\"")" ]; then ok "AC-3 service:logmark returns the marker"; else bad "AC-3 service:logmark does not return the marker"; fi
if [ -z "$(query "service:hello \"$m1\"")" ]; then ok "AC-3 service:hello does not return it"; else bad "AC-3 service:hello returned the marker"; fi
t=$(jq -r '._time' <<<"$(head -n 1 <<<"$out")" 2>/dev/null || true)
if [ -n "$t" ] && [ "$t" != null ]; then
  before=$(date -u -d "${t%%.*}Z - 1 hour" +%Y-%m-%dT%H:%M:%SZ)
  if [ -z "$(query "\"$m1\"" -d start=2020-01-01T00:00:00Z -d "end=$before")" ]; then ok "AC-3 a window ending before its _time returns nothing"; else bad "AC-3 window before the marker returned it"; fi
else bad "AC-3 could not read _time of the marker"; fi

# ---- AC-4: container logs of different services in one store ----------------------------------------
if [ -n "$(query 'service:step-ca')" ] || [ -n "$(query 'service:pki-sample')" ]; then ok "AC-4 step-ca/pki-sample lines are in the store"; else bad "AC-4 no step-ca or pki-sample lines"; fi
if [ -n "$(query 'service:logmark')" ]; then ok "AC-4 logmark lines are in the same store"; else bad "AC-4 no logmark lines"; fi

# ---- AC-8: a recreated container (new ID) is still collected; older lines remain ------------------------
m2=$(new_mark)
emit "$m2"
if poll "\"$m2\"" "$poll_timeout" >/dev/null; then ok "AC-8 marker from the recreated container found"; else bad "AC-8 marker from the recreated container not found"; fi
if [ -n "$(query "\"$m1\"")" ]; then ok "AC-8 the earlier marker is still queryable"; else bad "AC-8 the earlier marker disappeared"; fi

finish
