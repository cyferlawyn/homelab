#!/usr/bin/env bash
# Spec 005 AC-10, 11: certificate from the lab CA (verification never disabled) and Basic Auth on UI and API.
# shellcheck source=scripts/logs-smoke.d/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# ---- AC-10: TLS from the lab CA, verification never disabled -----------------------------------------
if authed -sS --max-time 20 -o /dev/null -w '%{http_code}' "https://$name/select/vmui/" 2>/dev/null | grep -qx 200; then ok "AC-10 curl --cacert succeeds"; else bad "AC-10 curl --cacert failed"; fi
if docker run --rm --network lab-dns --dns "$dns" --read-only --cap-drop ALL -v "$tmp/netrc:/n/netrc:ro" "$client_image" \
  --netrc-file /n/netrc -sS --max-time 20 -o /dev/null "https://$name/select/vmui/" >/dev/null 2>&1; then
  bad "AC-10 the same call without --cacert succeeded"
else ok "AC-10 without --cacert verification fails"; fi
# Assemble the patterns so this file does not match itself.
pat="(^|[[:space:]])(-""k|--insec""ure|--no-check-cert""ificate)([[:space:]]|\$)"
if grep -rEn -e "$pat" infra/logs scripts/logs-*.sh scripts/logs-smoke.d >/dev/null 2>&1; then
  bad "AC-10 certificate verification is disabled somewhere (grep hit)"
  grep -rEn -e "$pat" infra/logs scripts/logs-*.sh scripts/logs-smoke.d || true
else ok "AC-10 no verification-disabling flag in infra/logs or scripts/logs-*"; fi

# ---- AC-11: Basic Auth on the API and the UI --------------------------------------------------------
for path in /select/vmui/ /select/logsql/query; do
  extra=()
  [ "$path" = /select/logsql/query ] && extra=(--data-urlencode "query=*" -d limit=1)
  nocred=$(client lab-dns -sS --max-time 20 -o /dev/null -w '%{http_code}' "${extra[@]}" "https://$name$path" 2>/dev/null || true)
  withcred=$(authed -sS --max-time 20 -o /dev/null -w '%{http_code}' "${extra[@]}" "https://$name$path" 2>/dev/null || true)
  if [ "$nocred" = 401 ]; then ok "AC-11 $path without credentials -> 401"; else bad "AC-11 $path without credentials -> $nocred"; fi
  if [ "$withcred" = 200 ]; then ok "AC-11 $path with credentials -> 200"; else bad "AC-11 $path with credentials -> $withcred"; fi
done

finish
