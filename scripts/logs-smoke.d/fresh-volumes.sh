#!/usr/bin/env bash
# Spec 005 AC-13: after removing the log volumes, bootstrap and up, the marker query works with no manual step.
# Destructive for the stored logs (not for the rest of the stack), so it runs last.
# shellcheck source=scripts/logs-smoke.d/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

old=$(new_mark)
emit "$old"
if ! poll "\"$old\"" "$poll_timeout" >/dev/null; then bad "AC-13 could not store a marker before wiping the volumes"; finish; fi

# The emitter keeps the old marker in its json-file log; a collector with empty positions would read it again.
# Remove it first so the old marker can only come back if the volumes were not really fresh.
lm down -v >/dev/null 2>&1
vols=$(docker inspect -f '{{range .Mounts}}{{if .Name}}{{.Name}} {{end}}{{end}}' victorialogs logcollector 2>/dev/null | tr -s ' \n' ' ')
docker compose rm -sf victorialogs logcollector >/dev/null 2>&1
# shellcheck disable=SC2086  # word splitting of the volume names is intended
[ -n "$vols" ] && docker volume rm $vols >/dev/null 2>&1
./scripts/logs-bootstrap.sh >/dev/null
docker compose up -d --wait --wait-timeout 180 victorialogs logcollector >/dev/null 2>&1 || true
m5=$(new_mark)
emit "$m5"
if poll "\"$m5\"" "$poll_timeout" >/dev/null; then ok "AC-13 after removing the log volumes, bootstrap and up the marker query works without manual steps"; else bad "AC-13 query does not work on fresh log volumes"; fi
if [ -z "$(query "\"$old\"")" ]; then ok "AC-13 the volumes were really fresh (old marker gone)"; else bad "AC-13 old data still present"; fi

finish
