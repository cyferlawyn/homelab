#!/usr/bin/env bash
# Spec 011 AC-5: the rules that decide "is this certificate or container a real problem" must not hard-code
# job, instance or Compose service names. Exemptions are declared with the service (the target label
# self_renewed in its probe job, the Compose label lab.oneshot) and the rules only select on those labels.
#
#   scripts/monitoring-rules-check.sh            checks infra/monitoring/rendered/rules (run scripts/monitoring-render.sh first)
#   RULES_DIR=<dir> scripts/monitoring-rules-check.sh   checks another directory (used by the negative tests)
#
# Guarded alerts: CertificateExpiringSoon, CertificateExpiryCritical, ContainerDown. Their expressions may
# use `job`, `instance` and `com_docker_compose_service` only as aggregation keys or with an empty match
# (`!=""`), never compared to a name. The older TargetDown and monitoring-self rules name the monitoring
# components on purpose (spec 004) and are not guarded here.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

rules_dir=${RULES_DIR:-infra/monitoring/rendered/rules}
guarded='CertificateExpiringSoon|CertificateExpiryCritical|ContainerDown'
fail=0

shopt -s nullglob
files=("$rules_dir"/*.rules.yml)
if [ "${#files[@]}" -eq 0 ]; then
  echo "FAIL no rendered rules in $rules_dir (run scripts/monitoring-render.sh)" >&2
  exit 1
fi

found_guarded=0
for f in "${files[@]}"; do
  out=$(awk -v guarded="^(${guarded})$" '
    /^[[:space:]]*- alert:/ { name = $3; next }
    /^[[:space:]]*(#|summary:|description:|for:|severity:|labels:|annotations:)/ { next }
    name ~ guarded {
      seen[name] = 1
      if (match($0, /(job|instance|com_docker_compose_service)[[:space:]]*(=~|!~|!=|=)[[:space:]]*"[^"]+"/)) {
        printf "BAD %s: %s: %s\n", FILENAME, name, substr($0, RSTART, RLENGTH)
      }
    }
    END { for (n in seen) printf "SEEN %s\n", n }
  ' "$f")
  while IFS= read -r line; do
    case "$line" in
      "SEEN "*) found_guarded=$((found_guarded + 1)) ;;
      "BAD "*) echo "FAIL hard-coded name in a guarded rule: ${line#BAD }"; fail=1 ;;
    esac
  done <<<"$out"
done

if [ "$found_guarded" -lt 3 ]; then
  echo "FAIL expected the guarded alerts ($guarded) in $rules_dir, found $found_guarded"
  fail=1
fi
if [ "$fail" -eq 0 ]; then
  echo "ok   AC-5 guarded rules select on labels only, no hard-coded job, instance or service name"
fi
exit "$fail"
